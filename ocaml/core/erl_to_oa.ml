(* Erlang -> open automata (see help/Erlang-to-OA.md).

   Only communication is kept; data is abstracted away. The result has
   - one closed OA per participant: a process created by spawn, or an
     exported function that sends or receives a message;
   - one buffer OA per participant: its mailbox, of size 1, with the
     participant plugged into its hole;
   - a coordinator, with one hole per participant, that forwards each
     message from the sender's buffer to the receiver's buffer;
   - the compositions buffer_P[P/P] and coordinator[...].

   erl_to_oa (at the end of the file) runs three steps:
   1. parse      (erl_parse.ml): Erlang text -> syntax tree;
   2. translate: syntax tree -> [result], the open automata. Phase 1
      executes the exported functions and the participants abstractly and
      builds one ε-automaton per process; it is repeated so that pids sent
      in messages reach the receives that get them; phase 2 resolves the
      destinations and the receives, and builds the network configuration
      (who sends what to whom); it rejects the programs where the
      destination of a send cannot be computed (no dynamic networks) and
      those where a process sends a message to itself; phase 3 removes ε moves, minimises,
      and builds the mailboxes and the coordinator;
   3. print_oa:  [result] -> OA text. *)

open Erl_parse
module O = Oa_syntax

let fail fmt = Printf.ksprintf failwith fmt

(* ------------------------------------------------------- abstract values *)

type value =
  | VPid of int  (* a participant *)
  | VExt  (* a process outside the analysis (unused for now) *)
  | VAtom of string
  | VFun of fn
  | VTuple of value list  (* a tuple: messages carry pids this way *)
  | VOneOf of int list  (* one of these participants (sorted, at least 2): branches that meet *)
  | VList of value list
      (* a list: what its elements can be (distinct values; [] for the empty
         list); its length is not known *)
  | VData  (* certainly not a process: a number, a string... *)
  | VNone  (* no value yet: what a recursive call returns before its first result *)
  | VUnknown

and fn =
  | Lambda of expr * string option * clause list * env  (* the Fun node, its name, clauses, captured env *)
  | Local of string * int

and env = (string * value) list

(* The part of a value that distinguishes calls (finite). *)
type key_val = KPid of int | KExt | KAtom of string | KFun of int | KLocal of string * int | KUnk

let key_of = function
  | VPid p -> KPid p
  | VExt -> KExt
  | VAtom a -> KAtom a
  | VFun (Lambda (e, _, _, _)) -> KFun e.id
  | VFun (Local (f, n)) -> KLocal (f, n)
  | VTuple _ | VList _ | VOneOf _ | VData | VNone | VUnknown -> KUnk

let rec same_value a b =
  match (a, b) with
  | VFun (Lambda (e1, _, _, _)), VFun (Lambda (e2, _, _, _)) -> e1.id = e2.id
  | VFun (Local (f, n)), VFun (Local (g, m)) -> f = g && n = m
  | VFun _, _ | _, VFun _ -> false
  | VTuple xs, VTuple ys | VList xs, VList ys -> List.length xs = List.length ys && List.for_all2 same_value xs ys
  | (VTuple _ | VList _), _ | _, (VTuple _ | VList _) -> false
  | _ -> a = b

(* The value a message carries to another process: pids, atoms and tuples
   of them (funs are not followed; tuples are cut at depth 4). *)
let rec msg_value ?(depth = 0) = function
  | VTuple vs when depth < 4 -> VTuple (List.map (msg_value ~depth:(depth + 1)) vs)
  | VList vs when depth < 4 -> VList (List.map (msg_value ~depth:(depth + 1)) vs)
  | (VPid _ | VExt | VAtom _ | VOneOf _ | VData | VNone) as v -> v
  | _ -> VUnknown

(* ------------------------------------------------------------- automata *)

type dest = DPid of int | DOneOf of int list | DExt | DName of string | DData | DUnknown

type label =
  | Eps
  | ASend of dest * string * int * value  (* destination, message tag, line, message *)
  | ARecv of string option * int list option
      (* tag accepted (None: any message); the senders it is for (None: any) *)
  | A of O.action  (* resolved *)

type nfa = { mutable edges : (int * label * int) list; mutable nstates : int }

let max_states = 100_000
let total_states = ref 0

let new_state (a : nfa) =
  incr total_states;
  if !total_states > max_states then
    fail "the program is too large to translate (more than %d states): too much inlining" max_states;
  a.nstates <- a.nstates + 1;
  a.nstates - 1

let edge (a : nfa) s l t = a.edges <- (s, l, t) :: a.edges

(* ---------------------------------------------------------- participants *)

type participant = {
  pid : int;
  mutable pname : string;
  site : expr;  (* the spawn call; for an exported function, its name *)
  proot : string option;  (* Some f: the process of exported function f *)
  target : fn;
  mutable args : value list;
  mutable nfa : nfa;
  mutable final : int;
  mutable analysed : bool;
}

(* A call being analysed. Its recursive calls jump back to [entry]; when
   they bring values the body has not seen ([args] joined), or when its
   result grows ([ret]), the body is analysed again ([again]). *)
type frame = {
  key : string * int * key_val list;
  entry : int;
  exit : int;
  mutable args : value list;
  mutable ret : value;
  mutable again : bool;
}

type ctx = {
  self : value;
  nfa_ : nfa;
  mutable stack : frame list;
  root : string option;  (* Some f: the process of exported function f *)
}

type world = {
  m : modul;
  funs : (string * int, fdef) Hashtbl.t;
  parts : (int, participant) Hashtbl.t;  (* by pid *)
  by_site : (int, participant) Hashtbl.t;  (* by spawn site id *)
  queue : participant Queue.t;
  registry : (string, int) Hashtbl.t;
  hints : (int, string) Hashtbl.t;  (* spawn site id -> variable bound to its pid *)
  notes : (int * string, unit) Hashtbl.t;  (* reports for the header: line, text *)
  root_notes : (string * int * string, unit) Hashtbl.t;  (* exported function, line, text *)
  facts : (int, (int * string * value) list) Hashtbl.t;
      (* the messages each participant can receive (sender, tag, message),
         from the previous round of the analysis (see translate) *)
}

let note w line fmt = Printf.ksprintf (fun s -> Hashtbl.replace w.notes (line, s) ()) fmt

(* --------------------------------------------------------- message tags *)

(* Names usable in OA text. *)
let sanitize s =
  let b = Bytes.of_string s in
  Bytes.iteri (fun i c -> if not (is_alnum c) || c = '@' then Bytes.set b i '_') b;
  let s = Bytes.to_string b in
  if s = "" then "x" else s

(* The tag of a message: its atom, or the first atom of a tuple. *)
let tag_of env (e : expr) =
  let atom e =
    match e.d with
    | Atom a -> Some a
    | Var x -> ( match List.assoc_opt x env with Some (VAtom a) -> Some a | _ -> None)
    | _ -> None
  in
  let t =
    match e.d with
    | Tuple es -> List.find_map atom es
    | _ -> atom e
  in
  sanitize (Option.value t ~default:"msg")

(* The tag a receive pattern accepts; None for any message. *)
let rec pattern_tag (p : expr) : string option =
  match p.d with
  | Var _ -> None
  | Atom a -> Some (sanitize a)
  | Tuple es -> Option.map sanitize (List.find_map (fun e -> match e.d with Atom a -> Some a | _ -> None) es)
  | Match (a, b) -> ( match pattern_tag a with Some t -> Some t | None -> pattern_tag b)
  | _ -> Some "msg"

(* ------------------------------------------------------------- bindings *)

let rec pattern_vars (p : expr) acc =
  match p.d with
  | Var x when x <> "_" -> x :: acc
  | Var _ | Atom _ | Lit | Macro _ -> acc
  | Tuple es | Op es -> List.fold_left (fun acc e -> pattern_vars e acc) acc es
  | List (es, t) ->
      let acc = List.fold_left (fun acc e -> pattern_vars e acc) acc es in
      Option.fold ~none:acc ~some:(fun t -> pattern_vars t acc) t
  | Match (a, b) -> pattern_vars a (pattern_vars b acc)
  | _ -> acc

(* What an element of a list can be. *)
let rec elem = function [] -> VNone | v :: vs -> List.fold_left join_two v vs

(* The values of two lists' elements, without repeats; more than 6 are
   merged into one. *)
and union xs ys =
  let u = List.fold_left (fun acc y -> if List.exists (same_value y) acc then acc else acc @ [ y ]) xs ys in
  if List.length u > 6 then [ elem u ] else u

(* Binds the variables of pattern [p] matched against value [v]. *)
and bind env (p : expr) (v : value) : env =
  match (p.d, v) with
  | Var "_", _ -> env
  | Var x, _ -> if List.mem_assoc x env then env else (x, v) :: env
  | Match (a, b), _ -> bind (bind env a v) b v
  | Tuple ps, VTuple vs when List.length ps = List.length vs -> List.fold_left2 bind env ps vs
  | List (ps, tail), VList es ->
      (* every element pattern gets what an element can be; the tail is a list of the same *)
      let el = elem es in
      let env = List.fold_left (fun env p -> bind env p el) env ps in
      Option.fold ~none:env ~some:(fun t -> bind env t v) tail
  | _ -> List.fold_left (fun env x -> if List.mem_assoc x env then env else (x, VUnknown) :: env) env (pattern_vars p [])

(* Joins the environments at the end of branches: a variable keeps its
   value if all branches agree. *)
and join_two a b =
  if same_value a b then a
  else
    match (a, b) with
    | VNone, v | v, VNone -> v
    | VList xs, VList ys -> VList (union xs ys)
    | (VPid _ | VOneOf _), (VPid _ | VOneOf _) ->
        let ps = function VPid p -> [ p ] | VOneOf ps -> ps | _ -> [] in
        VOneOf (List.sort_uniq compare (ps a @ ps b))
    | VTuple xs, VTuple ys when List.length xs = List.length ys -> VTuple (List.map2 join_two xs ys)
    (* sending to data fails: as a destination, only the processes count *)
    | VData, ((VPid _ | VOneOf _) as v) | ((VPid _ | VOneOf _) as v), VData -> v
    | _ -> VUnknown

let join_env (base : env) (envs : env list) : env =
  match envs with
  | [] -> base
  | e0 :: rest ->
      List.filter_map
        (fun (x, v) ->
          if List.for_all (fun e -> List.mem_assoc x e) rest then
            Some (x, List.fold_left (fun v e -> join_two v (List.assoc x e)) v rest)
          else None)
        e0

(* Values nested deeper than 4 are cut (unknown), so that loops building
   ever deeper values stop. *)
let rec cap ?(depth = 0) v =
  match v with
  | VTuple vs -> if depth >= 4 then VUnknown else VTuple (List.map (cap ~depth:(depth + 1)) vs)
  | VList vs -> if depth >= 4 then VUnknown else VList (List.map (cap ~depth:(depth + 1)) vs)
  | v -> v

(* Whether pattern [p] can match value [v] (an unknown part matches). *)
let rec may_match (p : expr) (v : value) =
  match (p.d, v) with
  | Atom a, VAtom b -> a = b
  | Atom _, (VTuple _ | VList _ | VPid _ | VOneOf _ | VData) -> false
  | Tuple ps, VTuple vs -> List.length ps = List.length vs && List.for_all2 may_match ps vs
  | Tuple _, (VAtom _ | VList _ | VPid _ | VOneOf _ | VData) -> false
  | List ([], _), VList _ -> true  (* the length is not known: [] may match *)
  | List (_ :: _, _), VList es -> es <> []
  | List _, (VAtom _ | VTuple _ | VPid _ | VOneOf _) -> false
  | Match (a, b), _ -> may_match a v && may_match b v
  | _ -> true

let join_values = function
  | [] -> VUnknown
  | v :: vs -> List.fold_left join_two v vs

(* ------------------------------------------------------ abstract execution *)

let spawn_names = [ "spawn"; "spawn_link"; "spawn_monitor"; "spawn_opt" ]

(* Executes [e] from state [s]: its value, the environment after it, and
   the state where it ends. *)
let rec exec w (c : ctx) (env : env) (e : expr) (s : int) : value * env * int =
  match e.d with
  | Var x -> (Option.value (List.assoc_opt x env) ~default:VUnknown, env, s)
  | Atom a -> (VAtom a, env, s)
  | Lit -> (VData, env, s)
  | Macro _ -> (VUnknown, env, s)
  | Tuple es ->
      let vs, env, s = values w c env es s in
      (VTuple vs, env, s)
  | Op es ->
      let env, s = seq_effects w c env es s in
      (VData, env, s)
  | List (es, t) ->
      let vs, env, s = values w c env (es @ Option.to_list t) s in
      let heads, tail = match t with None -> (vs, None) | Some _ -> (List.filteri (fun i _ -> i < List.length es) vs, Some (List.nth vs (List.length es))) in
      let els =
        match tail with
        | None | Some (VList []) -> union [] heads
        | Some (VList ts) -> union ts heads
        | Some _ -> union [ VUnknown ] heads
      in
      (VList els, env, s)
  | Match (p, rhs) ->
      (match (p.d, rhs.d) with
      | Var x, (Call _ | Remote _) -> Hashtbl.replace w.hints rhs.id x
      | _ -> ());
      let v, env, s = exec w c env rhs s in
      (v, bind env p v, s)
  | Send (d, msg) ->
      let vd, env, s = exec w c env d s in
      let vm, env, s = exec w c env msg s in
      send w c env vd msg vm e.line s |> fun s -> (vm, env, s)
  | Call (callee, args) -> call w c env e callee args s
  | Remote (m, f, args) -> remote w c env e m f args s
  | Fun (name, cs) -> (VFun (Lambda (e, name, cs, env)), env, s)
  | FunRef (None, { d = Atom f; _ }, n) -> (VFun (Local (f, n)), env, s)
  | FunRef (Some { d = Atom m; _ }, { d = Atom f; _ }, n) when m = w.m.mname -> (VFun (Local (f, n)), env, s)
  | FunRef _ -> (VUnknown, env, s)
  | Block es -> body w c env es s
  | If cs -> branches w c env (List.map (fun cl -> (cl, s, env)) cs)
  | Case (x, cs) ->
      let v, env, s = exec w c env x s in
      branches w c env (List.map (fun cl -> (cl, s, bind env (List.hd cl.pats) v)) cs)
  | Receive (cs, after) ->
      (* the messages this process can receive (previous round): a clause
         whose variables get different values from different messages is
         split, one arm per value, each for the senders of that value *)
      let inbox = match c.self with VPid me -> Option.value (Hashtbl.find_opt w.facts me) ~default:[] | _ -> [] in
      let arms =
        List.concat_map
          (fun cl ->
            let p = List.hd cl.pats in
            let tag = pattern_tag p in
            Option.iter
              (fun f ->
                Hashtbl.replace w.root_notes
                  (f, cl.cline, Printf.sprintf "receive in the process of exported function %s (not a participant): not recorded" f) ())
              c.root;
            let vars = pattern_vars p [] in
            let bound env' = List.map (fun x -> Option.value (List.assoc_opt x env') ~default:VUnknown) vars in
            (* groups of (bindings, senders) *)
            let groups =
              List.fold_left
                (fun groups (snd, t, v) ->
                  if (tag = None || tag = Some t) && may_match p v then
                    let b = bound (bind env p v) in
                    match List.partition (fun (b', _) -> List.for_all2 same_value b b') groups with
                    | [ (_, ss) ], rest -> (b, if List.mem snd ss then ss else snd :: ss) :: rest
                    | _ -> (b, [ snd ]) :: groups
                  else groups)
                [] inbox
              |> List.rev
            in
            let arm senders env' =
              let s' = new_state c.nfa_ in
              edge c.nfa_ s (ARecv (tag, senders)) s';
              (cl, s', env')
            in
            match groups with
            | [] -> [ arm None (bind env p VUnknown) ]
            | [ (b, _) ] -> [ arm None (List.fold_left2 (fun env x v -> (x, v) :: List.remove_assoc x env) env vars b) ]
            | gs ->
                List.map
                  (fun (b, ss) ->
                    arm (Some (List.sort compare ss)) (List.fold_left2 (fun env x v -> (x, v) :: List.remove_assoc x env) env vars b))
                  gs)
          cs
      in
      let arms =
        match after with
        | None -> arms
        | Some (t, b) ->
            let _, env', s' = exec w c env t s in
            arms @ [ ({ pats = []; guard = []; body = b; cline = e.line }, s', env') ]
      in
      branches w c env arms
  | Try (b, ofs, catches, after) ->
      let v, env1, s1 = body w c env b s in
      let v1, env1, s1 =
        if ofs = [] then (v, env1, s1) else branches w c env1 (List.map (fun cl -> (cl, s1, bind env1 (List.hd cl.pats) v)) ofs)
      in
      let v, env2, s2 =
        if catches = [] then (v1, env1, s1)
        else begin
          (* an exception may stop the body at its start or at its end *)
          let k = new_state c.nfa_ in
          edge c.nfa_ s Eps k;
          edge c.nfa_ s1 Eps k;
          let j = new_state c.nfa_ in
          edge c.nfa_ s1 Eps j;
          let vc, envc, sc = branches w c env (List.map (fun cl -> (cl, k, bind env (List.hd cl.pats) VUnknown)) catches) in
          edge c.nfa_ sc Eps j;
          (join_values [ v1; vc ], join_env env [ env1; envc ], j)
        end
      in
      let _, _, s3 = body w c env2 after s2 in
      (v, env2, s3)
  | Comp (x, qs) ->
      (* the generators are evaluated once; the element 0..n times *)
      let env', s =
        List.fold_left
          (fun (env, s) q ->
            match q with
            | Gen (p, src) ->
                (* the pattern gets what an element of the list can be *)
                let v, env, s = exec w c env src s in
                (bind env p (match v with VList es -> elem es | _ -> VUnknown), s)
            | Filter f ->
                let _, env, s = exec w c env f s in
                (env, s))
          (env, s) qs
      in
      let j = new_state c.nfa_ in
      edge c.nfa_ s Eps j;
      let _, _, s' = exec w c env' x j in
      edge c.nfa_ s' Eps j;
      (VUnknown, env, j)
  | Catch x ->
      let v, env, s = exec w c env x s in
      (v, env, s)

and seq_effects w c env es s =
  List.fold_left
    (fun (env, s) e ->
      let _, env, s = exec w c env e s in
      (env, s))
    (env, s) es

and values w c env es s =
  let vs, env, s =
    List.fold_left
      (fun (vs, env, s) e ->
        let v, env, s = exec w c env e s in
        (v :: vs, env, s))
      ([], env, s) es
  in
  (List.rev vs, env, s)

and body w c env es s =
  List.fold_left
    (fun (_, env, s) e -> exec w c env e s)
    (VUnknown, env, s) es

(* Each arm (clause, start state, env) runs its body; they meet in a new state. *)
and branches w c env (arms : (clause * int * env) list) =
  let j = new_state c.nfa_ in
  let results =
    List.map
      (fun (cl, s, env) ->
        let v, env', s' = body w c env cl.body s in
        edge c.nfa_ s' Eps j;
        (v, env'))
      arms
  in
  (join_values (List.map fst results), join_env env (List.map snd results), j)

and send w c env vd msg vm line s =
  let tag = tag_of env msg in
  let dest =
    match vd with
    | VPid p -> DPid p
    | VOneOf ps -> DOneOf ps
    | VData | VList _ | VNone -> DData
    | VExt -> DExt
    | VAtom a -> DName a
    | _ -> DUnknown
  in
  Option.iter
    (fun f ->
      Hashtbl.replace w.root_notes
        (f, line, Printf.sprintf "send of %s in the process of exported function %s (not a participant): not recorded" tag f) ())
    c.root;
  let s' = new_state c.nfa_ in
  edge c.nfa_ s (ASend (dest, tag, line, msg_value vm)) s';
  s'

and call w c env e callee args s =
  match callee.d with
  | Atom f -> (
      let n = List.length args in
      match (f, n) with
      | "self", 0 -> (c.self, env, s)
      | sp, _ when List.mem sp spawn_names -> spawn w c env e args s
      | "register", 2 ->
          let vs, env, s = values w c env args s in
          (match vs with
          | [ VAtom a; VPid p ] -> Hashtbl.replace w.registry a p
          | [ VAtom a; _ ] -> note w e.line "register(%s, ...): the process is not a participant; sends to %s have an unknown destination" a a
          | _ -> ());
          (VAtom "true", env, s)
      | "unregister", 1 ->
          let _, env, s = values w c env args s in
          (VAtom "true", env, s)
      | "whereis", 1 ->
          let vs, env, s = values w c env args s in
          ((match vs with [ VAtom a ] -> VAtom a | _ -> VUnknown), env, s)
      | _ when Hashtbl.mem w.funs (f, n) ->
          let vs, env, s = values w c env args s in
          let v, s = call_local w c f vs s in
          (v, env, s)
      | _ ->
          (* a built-in function: only the effects of its arguments *)
          let vs, env, s = values w c env args s in
          let s = run_funs w c vs s in
          (VUnknown, env, s))
  | _ ->
      let vf, env, s = exec w c env callee s in
      let vs, env, s = values w c env args s in
      let v, s = apply w c vf vs s in
      (v, env, s)

and remote w c env e m f args s =
  let vm, env, s = exec w c env m s in
  let vf, env, s = exec w c env f s in
  match (vm, vf) with
  | VAtom "erlang", VAtom "send" when List.length args >= 2 ->
      let vd, env, s = exec w c env (List.nth args 0) s in
      let vmsg, env, s = exec w c env (List.nth args 1) s in
      let s = send w c env vd (List.nth args 1) vmsg e.line s in
      (vmsg, env, s)
  | VAtom "erlang", VAtom g -> call w c env e { f with d = Atom g } args s
  | VAtom mm, VAtom g when mm = w.m.mname && Hashtbl.mem w.funs (g, List.length args) ->
      let vs, env, s = values w c env args s in
      let v, s = call_local w c g vs s in
      (v, env, s)
  | _ ->
      let vs, env, s = values w c env args s in
      let s = run_funs w c vs s in
      (VUnknown, env, s)

(* The funs given to a function we do not know may run 0..n times. *)
and run_funs w c vs s =
  let fs = List.filter_map (function VFun f -> Some f | _ -> None) vs in
  if fs = [] then s
  else begin
    let j = new_state c.nfa_ in
    edge c.nfa_ s Eps j;
    List.iter
      (fun f ->
        let arity = match f with Local (_, n) -> n | Lambda (_, _, cl :: _, _) -> List.length cl.pats | _ -> 0 in
        let _, s' = apply w c (VFun f) (List.init arity (fun _ -> VUnknown)) j in
        edge c.nfa_ s' Eps j)
      fs;
    j
  end

and apply w c vf vs s =
  match vf with
  | VFun (Local (f, n)) when n = List.length vs && Hashtbl.mem w.funs (f, n) -> call_local w c f vs s
  | VFun (Lambda (fe, name, cs, fenv)) ->
      let key = ("fun#" ^ string_of_int fe.id, List.length vs, List.map key_of vs) in
      let fenv = match name with Some x -> (x, vf) :: fenv | None -> fenv in
      enter w c key cs fenv vs s
  | _ -> (VUnknown, s)

and call_local w c f vs s =
  let d = Hashtbl.find w.funs (f, List.length vs) in
  enter w c (f, d.arity, List.map key_of vs) d.clauses [] vs s

(* Runs the clauses of a function. A call already on the stack (recursion)
   jumps to the entry of that call, and returns from its exit. *)
and enter w c key cs env0 vs s =
  match List.find_opt (fun fr -> fr.key = key) c.stack with
  | Some fr ->
      edge c.nfa_ s Eps fr.entry;
      let r = new_state c.nfa_ in
      edge c.nfa_ fr.exit Eps r;
      let joined = List.map2 (fun a v -> cap (join_two a v)) fr.args vs in
      if not (List.for_all2 same_value joined fr.args) then (fr.args <- joined; fr.again <- true);
      (fr.ret, r)
  | None ->
      let entry = new_state c.nfa_ and exit = new_state c.nfa_ in
      edge c.nfa_ s Eps entry;
      let fr = { key; entry; exit; args = vs; ret = VNone; again = false } in
      let before = c.nfa_.edges in
      c.stack <- fr :: c.stack;
      let rec run k =
        fr.again <- false;
        c.nfa_.edges <- before;  (* forget the previous analysis of the body *)
        let results =
          List.map
            (fun cl ->
              let env = List.fold_left2 (fun env p v -> bind env p v) env0 cl.pats fr.args in
              let v, _, s' = body w c env cl.body entry in
              edge c.nfa_ s' Eps exit;
              v)
            cs
        in
        let ret = cap (List.fold_left join_two fr.ret results) in
        if not (same_value ret fr.ret) then (fr.ret <- ret; fr.again <- true);
        if fr.again then
          if k > 0 then run (k - 1)
          else begin
            (* still growing: give up on the values *)
            fr.args <- List.map (fun _ -> VUnknown) fr.args;
            fr.ret <- VUnknown;
            if k = 0 then run (-1)
          end
      in
      run 6;
      c.stack <- List.tl c.stack;
      (fr.ret, exit)

and spawn w c env e args s =
  let vs, env, s = values w c env args s in
  (* the list of arguments of spawn(M, F, Args): the values of its
     elements (their effects were run with the list) *)
  let rec static (e : expr) =
    match e.d with
    | Var x -> Option.value (List.assoc_opt x env) ~default:VUnknown
    | Atom a -> VAtom a
    | Call ({ d = Atom "self"; _ }, []) -> c.self
    | Fun (name, cs) -> VFun (Lambda (e, name, cs, env))
    | FunRef (None, { d = Atom f; _ }, n) -> VFun (Local (f, n))
    | Match (_, r) -> static r
    | Tuple es -> VTuple (List.map static es)
    | _ -> VUnknown
  in
  let list_values (a : expr) = match a.d with List (es, None) -> Some (List.map static es) | _ -> None in
  let target =
    match (args, vs) with
    | [ _ ], [ VFun f ] | [ _; _ ], [ _; VFun f ] -> Some (f, [])
    | [ _; _ ], [ VFun f; _ ] -> Some (f, [])
    | [ _; _; a ], [ VAtom m; VAtom f; _ ] | [ _; _; _; a ], [ _; VAtom m; VAtom f; _ ] ->
        if m <> w.m.mname then None
        else (
          match list_values a with
          | Some avs when Hashtbl.mem w.funs (f, List.length avs) -> Some (Local (f, List.length avs), avs)
          | _ -> None)
    | _ -> None
  in
  match target with
  | None ->
      note w e.line "spawn of a function this module does not define: no participant";
      (VUnknown, env, s)
  | Some (f, avs) -> (VPid (participant w e f avs), env, s)

and participant w site f avs =
  match Hashtbl.find_opt w.by_site site.id with
  | Some p ->
      (* the same site again: one participant; arguments that differ are
         joined (pids that differ give one of them) *)
      let widened = List.map2 (fun a b -> cap (join_two a b)) p.args avs in
      if not (List.for_all2 same_value widened p.args) then (
        p.args <- widened;
        if p.analysed then (p.analysed <- false; Queue.add p w.queue));
      p.pid
  | None ->
      let pid = Hashtbl.length w.parts in
      let p =
        { pid; pname = ""; site; proot = None; target = f; args = avs; nfa = { edges = []; nstates = 0 }; final = 0;
          analysed = false }
      in
      Hashtbl.add w.parts pid p;
      Hashtbl.add w.by_site site.id p;
      Queue.add p w.queue;
      pid

(* --------------------------------------------------------- the analysis *)

let analyse_participant w (p : participant) =
  let a = { edges = []; nstates = 0 } in
  let c = { self = VPid p.pid; nfa_ = a; stack = []; root = p.proot } in
  let s0 = new_state a in
  let _, s = apply w c (VFun p.target) p.args s0 in
  p.nfa <- a;
  p.final <- s;
  p.analysed <- true

(* An exported function runs in a process of its own. It gets a provisional
   participant; it is kept if it sends or receives a message (see translate). *)
let analyse_root w (f, n) =
  match Hashtbl.find_opt w.funs (f, n) with
  | None -> ()
  | Some d ->
      let pid = Hashtbl.length w.parts in
      let p =
        {
          pid;
          pname = "";
          site = { d = Atom f; line = d.fline; id = -1 - pid };
          proot = Some f;
          target = Local (f, n);
          args = List.init n (fun _ -> VUnknown);
          nfa = { edges = []; nstates = 0 };
          final = 0;
          analysed = false;
        }
      in
      Hashtbl.add w.parts pid p;
      analyse_participant w p

(* ------------------------------------------------------------ automata *)

(* ε-removal, reachable part, strong bisimulation minimisation. Returns
   states 0..n-1 (0 initial), finals and transitions. *)
let clean (nstates : int) (edges : (int * O.action option * int) list) (final : int list) =
  let eps = Array.make nstates [] and out = Array.make nstates [] in
  List.iter
    (fun (s, l, t) -> match l with None -> eps.(s) <- t :: eps.(s) | Some a -> out.(s) <- (a, t) :: out.(s))
    edges;
  let closure s =
    let seen = Hashtbl.create 8 in
    let todo = Stack.create () in
    Stack.push s todo;
    while not (Stack.is_empty todo) do
      let s = Stack.pop todo in
      if not (Hashtbl.mem seen s) then (Hashtbl.add seen s (); List.iter (fun t -> Stack.push t todo) eps.(s))
    done;
    Hashtbl.fold (fun s () acc -> s :: acc) seen []
  in
  let is_final = Array.make nstates false in
  List.iter (fun f -> is_final.(f) <- true) final;
  (* reachable states of the ε-free automaton, from 0 *)
  let succ = Hashtbl.create 64 and fin = Hashtbl.create 64 in
  let order = ref [] in
  let todo = Stack.create () in
  Stack.push 0 todo;
  while not (Stack.is_empty todo) do
    let s = Stack.pop todo in
    if not (Hashtbl.mem succ s) then begin
      let cl = closure s in
      let ts = List.sort_uniq compare (List.concat_map (fun s' -> out.(s')) cl) in
      Hashtbl.add succ s ts;
      if List.exists (fun s' -> is_final.(s')) cl then Hashtbl.replace fin s ();
      order := s :: !order;
      List.iter (fun (_, t) -> Stack.push t todo) ts
    end
  done;
  let states = List.rev !order in
  (* partition refinement *)
  let block = Hashtbl.create 64 in
  List.iter (fun s -> Hashtbl.replace block s (if Hashtbl.mem fin s then 1 else 0)) states;
  let nblocks = ref (-1) in
  let continue = ref true in
  while !continue do
    let sigs = Hashtbl.create 64 in
    let next = Hashtbl.create 64 in
    List.iter
      (fun s ->
        let sg =
          (Hashtbl.find block s, List.sort_uniq compare (List.map (fun (a, t) -> (a, Hashtbl.find block t)) (Hashtbl.find succ s)))
        in
        let b =
          match Hashtbl.find_opt sigs sg with
          | Some b -> b
          | None ->
              let b = Hashtbl.length sigs in
              Hashtbl.add sigs sg b;
              b
        in
        Hashtbl.replace next s b)
      states;
    let n = Hashtbl.length sigs in
    continue := n <> !nblocks;
    nblocks := n;
    Hashtbl.reset block;
    Hashtbl.iter (Hashtbl.replace block) next
  done;
  (* number the blocks in BFS order from the initial state *)
  let num = Hashtbl.create 64 in
  let q = Queue.create () in
  let add b = if not (Hashtbl.mem num b) then (Hashtbl.add num b (Hashtbl.length num); Queue.add b q) in
  let rep = Hashtbl.create 64 in
  List.iter (fun s -> let b = Hashtbl.find block s in if not (Hashtbl.mem rep b) then Hashtbl.add rep b s) states;
  add (Hashtbl.find block 0);
  let trans = ref [] in
  while not (Queue.is_empty q) do
    let b = Queue.pop q in
    let s = Hashtbl.find rep b in
    List.iter
      (fun (a, t) ->
        let bt = Hashtbl.find block t in
        add bt;
        trans := (Hashtbl.find num b, a, Hashtbl.find num bt) :: !trans)
      (Hashtbl.find succ s)
  done;
  let n = Hashtbl.length num in
  let finals =
    List.sort_uniq compare
      (List.filter_map (fun s -> if Hashtbl.mem fin s then Some (Hashtbl.find num (Hashtbl.find block s)) else None) states)
  in
  (n, finals, List.sort_uniq compare (List.rev !trans))

(* ------------------------------------------------------------ translate *)

let st i = O.S (Printf.sprintf "s%d" i)

(* -------------------------------------------------------------- result *)

(* The network configuration: who sends which message to whom. *)
type link = { sender : int; receiver : int; tag : string; lines : int list }

type network = link list  (* sorted by sender, receiver, tag *)

(* What the translation produces, and print_oa writes. *)
type result = {
  modname : string;
  participants : participant list;
  network : network;
  header_notes : (int * string) list;  (* line, text *)
  automata : O.oa list;  (* one per participant, in the same order *)
  buffers : O.oa list;  (* one per participant, in the same order *)
  coordinator : O.oa;
}

(* --------------------------------------------------------- step 3: print *)

(* The text of the translation: a header comment (module, participants,
   notes), then the participants, their mailboxes, the coordinator and the
   compositions. *)
let print_oa (r : result) : string =
  let mname = r.modname and parts = r.participants and notes = r.header_notes in
  let b = Buffer.create 4096 in
  Printf.bprintf b "# Open automata of the Erlang module %s (generated by Erlang -> OA).\n" mname;
  Printf.bprintf b "# Participants (one per spawn site, and the exported functions that communicate):\n";
  List.iter
    (fun p ->
      match (p.proot, p.target) with
      | Some _, Local (f, n) -> Printf.bprintf b "#   %s: exported function %s/%d (line %d)\n" p.pname f n p.site.line
      | _ ->
          Printf.bprintf b "#   %s: spawned at line %d%s\n" p.pname p.site.line
            (match p.target with Local (f, n) -> Printf.sprintf ", runs %s/%d" f n | Lambda _ -> ", runs a fun"))
    parts;
  let pname q = (List.find (fun p -> p.pid = q) parts).pname in
  if r.network <> [] then begin
    Printf.bprintf b "# Network (sender -> receiver: messages):\n";
    let rec groups = function
      | [] -> []
      | l :: _ as ls ->
          let same, rest = List.partition (fun x -> x.sender = l.sender && x.receiver = l.receiver) ls in
          same :: groups rest
    in
    List.iter
      (fun ls ->
        let l = List.hd ls in
        Printf.bprintf b "#   %s -> %s: %s\n" (pname l.sender) (pname l.receiver)
          (String.concat ", " (List.map (fun x -> x.tag) ls)))
      (groups r.network)
  end;
  if notes <> [] then begin
    Printf.bprintf b "# Notes:\n";
    List.iter (fun (l, s) -> Printf.bprintf b "#   line %d: %s\n" l s) notes
  end;
  let section title = Printf.bprintf b "\n# ---- %s\n\n" title in
  let blocks oas = List.iteri (fun i a -> if i > 0 then Buffer.add_char b '\n'; Buffer.add_string b (O.print a)) oas in
  section "participants";
  blocks r.automata;
  section "mailboxes (size 1)";
  blocks r.buffers;
  section "coordinator";
  Buffer.add_string b (O.print r.coordinator);
  section "composition";
  List.iter (fun p -> Printf.bprintf b "oa %s_mb = buffer_%s[%s/%s]\n" p.pname p.pname p.pname p.pname) parts;
  Printf.bprintf b "oa system = coordinator[%s]\n"
    (String.concat ", " (List.map (fun p -> Printf.sprintf "%s_mb/%s" p.pname p.pname) parts));
  Buffer.contents b

(* ----------------------------------------------------- step 2: translate *)

(* The open automata of a parsed module: phase 1 executes the processes
   abstractly, phase 2 resolves destinations and receives, phase 3 builds
   the participants, their mailboxes and the coordinator. *)
let translate (m : modul) : result =
  total_states := 0;
  let funs = Hashtbl.create 32 in
  List.iter (fun (d : fdef) -> Hashtbl.replace funs (d.name, d.arity) d) m.funs;
  if m.exports = [] then fail "no exported function: add -export([...]) to say where the program starts";
  List.iter
    (fun (f, n) -> if not (Hashtbl.mem funs (f, n)) then fail "%s/%d is exported but not defined" f n)
    m.exports;
  (* Phase 1, leaving out the exported functions in [skip] *)
  let run facts skip =
    total_states := 0;
    let w =
      {
        m;
        funs;
        parts = Hashtbl.create 8;
        by_site = Hashtbl.create 8;
        queue = Queue.create ();
        registry = Hashtbl.create 8;
        hints = Hashtbl.create 8;
        notes = Hashtbl.create 8;
        root_notes = Hashtbl.create 8;
        facts;
      }
    in
    List.iter (fun (f, n) -> if not (List.mem f skip) then analyse_root w (f, n)) m.exports;
    while not (Queue.is_empty w.queue) do
      let p = Queue.pop w.queue in
      if not p.analysed then analyse_participant w p
    done;
    let all = List.init (Hashtbl.length w.parts) (Hashtbl.find w.parts) in
    let spawned f = List.exists (fun p -> p.proot = None && match p.target with Local (g, _) -> g = f | Lambda _ -> false) all in
    (w, all, spawned, List.sort_uniq compare (List.filter_map (fun (f, _) -> if spawned f then Some f else None) m.exports))
  in
  (* An exported function that is also spawned is represented by the spawned
     process, so its root copy is dropped. Its spawns must not count either:
     with another self() they would make the spawned processes' arguments
     unknown. So analyse again without those roots, until the set is stable
     (at most a few rounds; otherwise keep every root). *)
  let rec settle facts skip k =
    let ((_, _, _, sp) as r) = run facts skip in
    if sp = skip then r else if k = 0 then run facts [] else settle facts sp (k - 1)
  in
  (* Pids travel in messages: the messages sent in one round (to a
     destination that is known) are what the receives of the next round
     match against, until nothing changes. *)
  let facts_of (w, all, _, _) =
    let t = Hashtbl.create 8 in
    List.iter
      (fun p ->
        List.iter
          (fun (_, l, _) ->
            match l with
            | ASend (d, tag, _, v) -> (
                let rs =
                  match d with
                  | DPid q -> [ q ]
                  | DOneOf qs -> qs
                  | DName a -> Option.to_list (Hashtbl.find_opt w.registry a)
                  | _ -> []
                in
                List.iter
                  (fun q ->
                    let fs = Option.value (Hashtbl.find_opt t q) ~default:[] in
                    if not (List.mem (p.pid, tag, v) fs) then Hashtbl.replace t q ((p.pid, tag, v) :: fs))
                  rs)
            | _ -> ())
          p.nfa.edges)
      all;
    Hashtbl.filter_map_inplace (fun _ fs -> Some (List.sort compare fs)) t;
    t
  in
  let canon t = List.sort compare (Hashtbl.fold (fun k v acc -> (k, v) :: acc) t []) in
  (* each round starts from the roots left out by the previous one, so that
     the participants keep their numbers (the facts refer to them) *)
  let rec rounds facts skip k =
    let ((_, _, _, sp) as r) = settle facts skip 4 in
    let facts' = facts_of r in
    if (canon facts' = canon facts && sp = skip) || k = 0 then r else rounds facts' sp (k - 1)
  in
  let w, all, spawned, _ = rounds (Hashtbl.create 1) [] 8 in
  (* participants: the spawned processes, and the exported functions that
     send or receive a message, unless they are also spawned (then the
     spawned process stands for them) *)
  let communicates p = List.exists (fun (_, l, _) -> match l with ASend _ | ARecv _ -> true | _ -> false) p.nfa.edges in
  let parts =
    List.filter (fun p -> match p.proot with None -> true | Some f -> communicates p && not (spawned f)) all
  in
  let kept q = List.exists (fun p -> p.pid = q) parts in
  if parts = [] then
    fail "no participant: no process is spawned and no exported function sends or receives a message";
  (* names *)
  let taken = Hashtbl.create 8 in
  List.iter
    (fun p ->
      let base =
        match (Hashtbl.find_opt w.hints p.site.id, p.target) with
        | _, Local (f, _) -> sanitize f
        | Some x, _ -> sanitize (String.uncapitalize_ascii x)
        | None, _ -> Printf.sprintf "p_%d" p.site.line
      in
      let reserved b =
        b = "coordinator" || b = "system"
        || (String.length b > 7 && String.sub b 0 7 = "buffer_")
        || (String.length b > 3 && String.sub b (String.length b - 3) 3 = "_mb")
      in
      let base = if reserved base then base ^ "_p" else base in
      let rec pick k = let n = if k = 1 then base else Printf.sprintf "%s_%d" base k in if Hashtbl.mem taken n then pick (k + 1) else n in
      let n = pick 1 in
      Hashtbl.add taken n ();
      p.pname <- n)
    parts;
  let name pid = (Hashtbl.find w.parts pid).pname in
  (* Phase 2: destinations *)
  (* the receivers of a send: Ok [] when it goes outside the participants
     (not recorded), Error reason when it cannot be computed *)
  let resolve p (d, tag, line) =
    let outside what =
      note w line "%s sends %s to %s (not a participant): not recorded" p.pname tag what;
      Ok []
    in
    match d with
    | DPid q when kept q -> Ok [ q ]
    | DPid q ->
        outside
          (Printf.sprintf "the process of exported function %s, which neither sends nor receives"
             (Option.value (Hashtbl.find w.parts q).proot ~default:"?"))
    | DOneOf qs ->
        (* one of several participants, depending on the branch taken before *)
        let ks, others = List.partition kept qs in
        if others <> [] then
          note w line "%s sends %s to one of several processes, some of which are not participants: those not recorded" p.pname tag;
        Ok ks
    | DExt -> outside "the process of an exported function"
    | DData ->
        note w line "%s sends %s to a value that is not a process (the send would fail): not recorded" p.pname tag;
        Ok []
    | DName a -> (
        match Hashtbl.find_opt w.registry a with
        | Some q when kept q -> Ok [ q ]
        | Some q -> outside (Printf.sprintf "%s, registered as %s" (Option.value (Hashtbl.find w.parts q).proot ~default:"?") a)
        | None -> Error (Printf.sprintf "no process is registered as %s" a))
    | DUnknown ->
        Error "the destination cannot be computed: a pid received in a message, or arguments that differ between spawns"
  in
  (* the network configuration *)
  let links = Hashtbl.create 16 in  (* (sender, receiver, tag) -> lines *)
  let add_link key line =
    let lines = Option.value (Hashtbl.find_opt links key) ~default:[] in
    Hashtbl.replace links key (if List.mem line lines then lines else line :: lines)
  in
  let undetermined = ref [] in  (* line, sender, tag, reason *)
  List.iter
    (fun p ->
      p.nfa.edges <-
        List.concat_map
          (fun (s, l, t) ->
            match l with
            | ASend (d, tag, line, _) -> (
                match resolve p (d, tag, line) with
                | Ok [] -> [ (s, Eps, t) ]
                | Ok rs ->
                    List.map
                      (fun r ->
                        add_link (p.pid, r, tag) line;
                        (s, A (O.Send (name r, tag)), t))
                      rs
                | Error why ->
                    undetermined := (line, p.pname, tag, why) :: !undetermined;
                    [ (s, Eps, t) ])
            | _ -> [ (s, l, t) ])
          p.nfa.edges)
    parts;
  (* a send whose destination cannot be computed: no dynamic networks *)
  (match List.sort_uniq compare !undetermined with
  | [] -> ()
  | (ln, p, m, why) :: rest ->
      fail "line %d: %s sends %s to a process that cannot be determined (%s): dynamic networks are not supported%s" ln p m why
        (if rest = [] then ""
         else
           Printf.sprintf " (also: %s)"
             (String.concat "; " (List.map (fun (ln, p, m, _) -> Printf.sprintf "line %d: %s sends %s" ln p m) rest))));
  let network =
    Hashtbl.fold
      (fun (sender, receiver, tag) lines acc -> { sender; receiver; tag; lines = List.sort compare lines } :: acc)
      links []
    |> List.sort (fun a b -> compare (a.sender, a.receiver, a.tag) (b.sender, b.receiver, b.tag))
  in
  (* a process that sends messages to itself is not supported *)
  (match
     List.sort compare
       (List.concat_map
          (fun l -> if l.sender = l.receiver then List.map (fun ln -> (ln, name l.sender, l.tag)) l.lines else [])
          network)
   with
  | [] -> ()
  | (ln, p, m) :: rest ->
      fail "line %d: %s sends %s to itself: programs where a process sends messages to itself are not supported%s" ln p m
        (if rest = [] then ""
         else
           Printf.sprintf " (also: %s)"
             (String.concat "; " (List.map (fun (ln, p, m) -> Printf.sprintf "line %d: %s sends %s to itself" ln p m) rest))));
  let comms = List.map (fun l -> (l.sender, l.receiver, l.tag)) network in
  let incoming p = List.filter_map (fun (s, r, m) -> if r = p.pid then Some (s, m) else None) comms in
  let outgoing p = List.filter_map (fun (s, r, m) -> if s = p.pid then Some (r, m) else None) comms in
  (* Phase 3: each participant *)
  let part_oa p =
    let inc = incoming p in
    let edges =
      List.concat_map
        (fun (s, l, t) ->
          match l with
          | Eps -> [ (s, None, t) ]
          | A a -> [ (s, Some a, t) ]
          | ARecv (tag, senders) ->
              List.filter_map
                (fun (snd, m) ->
                  if (tag = None || tag = Some m) && (senders = None || List.mem snd (Option.get senders)) then
                    Some (s, Some (O.Recv (name snd, m)), t)
                  else None)
                inc
          | ASend _ -> assert false)
        p.nfa.edges
    in
    let n, finals, trans = clean p.nfa.nstates edges [ p.final ] in
    {
      O.name = p.pname;
      holes = [];
      states = List.init n st;
      init = st 0;
      final = List.map st finals;
      trans = List.map (fun (s, a, t) -> { O.src = st s; lbl = { eta = []; alpha = a }; dst = st t }) trans;
    }
  in
  let buffer_oa p =
    let me = p.pname in
    let inc = incoming p and out = outgoing p in
    let full (s, m) = O.T [ O.S (name s); O.S m ] in
    let empty = O.S "empty" in
    let states = empty :: List.map full inc in
    let tr src eta alpha dst = { O.src; lbl = { eta; alpha }; dst } in
    let forward =
      List.concat_map
        (fun x ->
          List.map (fun (r, m) -> tr x [ (me, O.Send (name r, m)) ] (O.Int (me, name r, m)) x) out)
        states
    in
    let store =
      List.map
        (fun (s, m) -> tr empty [] (O.Int (name s, me, m)) (full (s, m)))
        inc
    in
    let deliver =
      List.map
        (fun (s, m) -> tr (full (s, m)) [ (me, O.Recv (name s, m)) ] (O.Name (Printf.sprintf "dlv_%s_%s_%s" me (name s) m)) empty)
        inc
    in
    { O.name = "buffer_" ^ me; holes = [ me ]; states; init = empty; final = [ empty ]; trans = store @ deliver @ forward }
  in
  let coordinator =
    let c0 = O.S "c0" in
    let tr eta alpha = { O.src = c0; lbl = { eta = O.sort_hmap eta; alpha }; dst = c0 } in
    let transfers =
      List.map
        (fun (s, r, m) ->
          let a = O.Int (name s, name r, m) in
          tr [ (name s, a); (name r, a) ] a)
        comms
    in
    let deliveries =
      List.map
        (fun (s, r, m) ->
          let a = O.Name (Printf.sprintf "dlv_%s_%s_%s" (name r) (name s) m) in
          tr [ (name r, a) ] a)
        comms
    in
    {
      O.name = "coordinator";
      holes = List.map (fun p -> p.pname) parts;
      states = [ c0 ];
      init = c0;
      final = [ c0 ];
      trans = transfers @ deliveries;
    }
  in
  (* actions of an exported function that is also spawned are already in
     its participant: no need to report them *)
  let is_part f = List.exists (fun p -> p.proot = Some f) parts in
  Hashtbl.iter (fun (f, l, s) () -> if not (spawned f || is_part f) then Hashtbl.replace w.notes (l, s) ()) w.root_notes;
  let notes = List.sort compare (Hashtbl.fold (fun k () acc -> k :: acc) w.notes []) in
  {
    modname = m.mname;
    participants = parts;
    network;
    header_notes = notes;
    automata = List.map part_oa parts;
    buffers = List.map buffer_oa parts;
    coordinator;
  }

(* ------------------------------------------------------------- all steps *)

(* Erlang source -> OA text. *)
let erl_to_oa (src : string) : string =
  if String.trim src = "" then fail "the Erlang source is empty";
  let m = parse src in  (* 1. Erlang text -> syntax tree (erl_parse.ml) *)
  let r = translate m in  (* 2. syntax tree -> open automata *)
  print_oa r  (* 3. open automata -> OA text *)
