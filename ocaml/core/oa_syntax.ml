(* The textual format of open automata (.oa), following the Rocq
   formalisation (open-automata/coordination/rocq/OA.v):

     oa Buffer                              an automaton
     holes P, Q                             its holes
     initial b0                             its initial state (exactly one)
     final b0                               its final states
     b0 -> b1 : {P: send} / push            transition with hole map {P ↦ send}
     p0 -> p1 : send                        transition with the empty hole map
     oa System = Buffer[Producer/P, ...]    composition (fill, left to right)

   Actions are names, interactions p->q:l, sends q!l or receives p?l.
   States are names or tuples (s1,...,sn); composition produces tuples.
   The format is line-based: one declaration or transition per line, and
   # starts a comment. *)

(* ------------------------------------------------------------------ AST *)

(* Position of a token: line (from 1), columns [col, stop) (from 1). *)
type pos = { line : int; col : int; stop : int }

type severity = Error | Warning | Hint

type diag = { pos : pos; severity : severity; msg : string }

type action =
  | Name of string
  | Int of string * string * string  (* p->q:l *)
  | Send of string * string  (* q!l *)
  | Recv of string * string  (* p?l *)

type state = S of string | T of state list

(* A hole map, sorted by hole; each hole occurs at most once. Holes not
   listed are not involved (None in OA.v). *)
type hmap = (string * action) list

type label = { eta : hmap; alpha : action }

type trans = { src : state; lbl : label; dst : state }

type oa = {
  name : string;
  holes : string list;
  states : state list;  (* every state, in order of first appearance *)
  init : state;
  final : state list;
  trans : trans list;
}

(* ------------------------------------------------------------ printing *)

let rec string_of_state = function
  | S x -> x
  | T l -> "(" ^ String.concat "," (List.map string_of_state l) ^ ")"

let string_of_action = function
  | Name a -> a
  | Int (p, q, l) -> Printf.sprintf "%s->%s:%s" p q l
  | Send (q, l) -> Printf.sprintf "%s!%s" q l
  | Recv (p, l) -> Printf.sprintf "%s?%s" p l

(* [sep] separates a hole from its action: ": " in .oa text, "↦" in dot. *)
let string_of_label ?(sep = ": ") ?(slash = " / ") { eta; alpha } =
  match eta with
  | [] -> string_of_action alpha
  | _ ->
      let b = List.map (fun (j, a) -> j ^ sep ^ string_of_action a) eta in
      "{" ^ String.concat ", " b ^ "}" ^ slash ^ string_of_action alpha

let print (a : oa) : string =
  let b = Buffer.create 1024 in
  Printf.bprintf b "oa %s\n" a.name;
  if a.holes <> [] then Printf.bprintf b "holes %s\n" (String.concat ", " a.holes);
  (* states named by no other line go on a "states" line *)
  let named = Hashtbl.create 16 in
  Hashtbl.replace named a.init ();
  List.iter (fun s -> Hashtbl.replace named s ()) a.final;
  List.iter (fun t -> Hashtbl.replace named t.src (); Hashtbl.replace named t.dst ()) a.trans;
  (match List.filter (fun s -> not (Hashtbl.mem named s)) a.states with
  | [] -> ()
  | iso -> Printf.bprintf b "states %s\n" (String.concat ", " (List.map string_of_state iso)));
  Printf.bprintf b "initial %s\n" (string_of_state a.init);
  if a.final <> [] then
    Printf.bprintf b "final %s\n" (String.concat ", " (List.map string_of_state a.final));
  List.iter
    (fun t ->
      Printf.bprintf b "%s -> %s : %s\n" (string_of_state t.src) (string_of_state t.dst)
        (string_of_label t.lbl))
    a.trans;
  Buffer.contents b

(* ---------------------------------------------------------------- lexer *)

type tok =
  | NAME of string
  | ARROW
  | COLON
  | COMMA
  | LBRACE
  | RBRACE
  | SLASH
  | BANG
  | QUEST
  | LPAR
  | RPAR
  | LBRACK
  | RBRACK
  | EQ
  | EOL

exception Syntax of pos * string

let string_of_tok = function
  | NAME x -> Printf.sprintf "`%s`" x
  | ARROW -> "`->`"
  | COLON -> "`:`"
  | COMMA -> "`,`"
  | LBRACE -> "`{`"
  | RBRACE -> "`}`"
  | SLASH -> "`/`"
  | BANG -> "`!`"
  | QUEST -> "`?`"
  | LPAR -> "`(`"
  | RPAR -> "`)`"
  | LBRACK -> "`[`"
  | RBRACK -> "`]`"
  | EQ -> "`=`"
  | EOL -> "the end of the line"

let is_name_char = function 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | '\'' -> true | _ -> false

(* The tokens of one line, ending with EOL. *)
let lex_line (line : int) (s : string) : (tok * pos) array =
  let n = String.length s in
  let toks = ref [] in
  let add t i j = toks := (t, { line; col = i + 1; stop = j + 1 }) :: !toks in
  let rec go i =
    if i >= n || s.[i] = '#' then add EOL i (max i n)
    else
      match s.[i] with
      | ' ' | '\t' | '\r' -> go (i + 1)
      | '-' when i + 1 < n && s.[i + 1] = '>' -> add ARROW i (i + 2); go (i + 2)
      | ':' -> add COLON i (i + 1); go (i + 1)
      | ',' -> add COMMA i (i + 1); go (i + 1)
      | '{' -> add LBRACE i (i + 1); go (i + 1)
      | '}' -> add RBRACE i (i + 1); go (i + 1)
      | '/' -> add SLASH i (i + 1); go (i + 1)
      | '!' -> add BANG i (i + 1); go (i + 1)
      | '?' -> add QUEST i (i + 1); go (i + 1)
      | '(' -> add LPAR i (i + 1); go (i + 1)
      | ')' -> add RPAR i (i + 1); go (i + 1)
      | '[' -> add LBRACK i (i + 1); go (i + 1)
      | ']' -> add RBRACK i (i + 1); go (i + 1)
      | '=' -> add EQ i (i + 1); go (i + 1)
      | c when is_name_char c && c <> '\'' ->
          let j = ref i in
          while !j < n && is_name_char s.[!j] do incr j done;
          add (NAME (String.sub s i (!j - i))) i !j;
          go !j
      | c ->
          let p = { line; col = i + 1; stop = i + 2 } in
          if c = '-' then raise (Syntax (p, "unexpected `-` (did you mean `->`?)"))
          else raise (Syntax (p, Printf.sprintf "unexpected character `%c`" c))
  in
  go 0;
  Array.of_list (List.rev !toks)

(* --------------------------------------------------------------- parser *)

(* A line of an explicit block. *)
type decl =
  | Holes of (string * pos) list
  | States of (state * pos) list
  | Initial of state * pos
  | Final of (state * pos) list
  | Trans of state * pos * state * pos * (string * pos * action) list * action

(* A composition M[S1/j1, ..., Sn/jn]; each fill is (S, its pos, j, its pos). *)
type expr = { base : string * pos; fills : (string * pos * string * pos) list }

type line =
  | Header of string * pos * expr option  (* oa NAME [= expr] *)
  | Decl of decl
  | Blank

type parser = { toks : (tok * pos) array; mutable i : int }

let peek p = fst p.toks.(p.i)
let peek_pos p = snd p.toks.(p.i)
let advance p = if p.i < Array.length p.toks - 1 then p.i <- p.i + 1

let error_at p what =
  raise (Syntax (peek_pos p, Printf.sprintf "expected %s, found %s" what (string_of_tok (peek p))))

let expect p t what = if peek p = t then advance p else error_at p what

let name p what =
  match peek p with
  | NAME x ->
      let pos = peek_pos p in
      advance p;
      (x, pos)
  | _ -> error_at p what

let span (a : pos) (b : pos) = { a with stop = b.stop }

(* The position of the last token read. *)
let last_pos p = snd p.toks.(max 0 (p.i - 1))

let action p =
  let a, _ = name p "an action" in
  match peek p with
  | ARROW ->
      advance p;
      let q, _ = name p "the receiver of the interaction (p->q:l)" in
      expect p COLON "`:` in the interaction (p->q:l)";
      let l, _ = name p "the label of the interaction (p->q:l)" in
      Int (a, q, l)
  | BANG ->
      advance p;
      Send (a, fst (name p "the label of the send (q!l)"))
  | QUEST ->
      advance p;
      Recv (a, fst (name p "the label of the receive (p?l)"))
  | _ -> Name a

let rec state p =
  match peek p with
  | NAME x ->
      advance p;
      S x
  | LPAR ->
      advance p;
      let rec items acc =
        let s = state p in
        match peek p with
        | COMMA -> advance p; items (s :: acc)
        | RPAR -> advance p; List.rev (s :: acc)
        | _ -> error_at p "`,` or `)` in the tuple"
      in
      T (items [])
  | _ -> error_at p "a state"

let state_pos p =
  let start = peek_pos p in
  let s = state p in
  (s, span start (last_pos p))

let comma_list p item =
  let rec go acc =
    let x = item p in
    if peek p = COMMA then (advance p; go (x :: acc)) else List.rev (x :: acc)
  in
  go []

let end_of_line p = if peek p <> EOL then error_at p "the end of the line"

let label p =
  match peek p with
  | LBRACE ->
      advance p;
      let binds =
        if peek p = RBRACE then []
        else
          comma_list p (fun p ->
              let j, jp = name p "a hole" in
              expect p COLON "`:` after the hole";
              (j, jp, action p))
      in
      expect p RBRACE "`,` or `}` in the hole map";
      expect p SLASH "`/` and the emitted action after the hole map";
      (binds, action p)
  | _ -> ([], action p)

let expr p =
  let base = name p "the name of an automaton" in
  let rec fills acc =
    match peek p with
    | LBRACK ->
        advance p;
        let fs =
          comma_list p (fun p ->
              let s, sp = name p "the automaton to plug (S in M[S/k])" in
              expect p SLASH "`/` (S/k: plug S into hole k)";
              let k, kp = name p "the hole to fill (k in M[S/k])" in
              (s, sp, k, kp))
        in
        expect p RBRACK "`,` or `]`";
        fills (acc @ fs)
    | _ -> acc
  in
  { base; fills = fills [] }

let keywords = [ "oa"; "holes"; "states"; "initial"; "final" ]

let parse_line (n : int) (s : string) : line =
  let p = { toks = lex_line n s; i = 0 } in
  let r =
    match peek p with
    | EOL -> Blank
    | NAME kw when List.mem kw keywords && fst p.toks.(1) <> ARROW -> (
        advance p;
        match kw with
        | "oa" ->
            let x, xp = name p "the name of the automaton" in
            if peek p = EQ then (
              advance p;
              Header (x, xp, Some (expr p)))
            else Header (x, xp, None)
        | "holes" -> Decl (Holes (comma_list p (fun p -> name p "a hole")))
        | "states" -> Decl (States (comma_list p state_pos))
        | "initial" ->
            let s, sp = state_pos p in
            Decl (Initial (s, sp))
        | _ -> Decl (Final (comma_list p state_pos)))
    | _ ->
        let src, sp = state_pos p in
        expect p ARROW "`->` (transitions are written s -> s' : label)";
        let dst, dp = state_pos p in
        expect p COLON "`:` and the label of the transition";
        let binds, alpha = label p in
        Decl (Trans (src, sp, dst, dp, binds, alpha))
  in
  end_of_line p;
  r

(* ------------------------------------------------------------- analysis *)

type block = {
  bname : string;
  bpos : pos;
  first : int;  (* line of the header *)
  last : int;  (* last line of the block *)
  body : [ `Explicit of decl list | `Composite of expr ];
}

(* The result of reading a file. *)
type file = {
  diags : diag list;  (* in order of position *)
  automata : (block * oa) list;  (* every automaton that could be built, in file order *)
}

let error pos msg = { pos; severity = Error; msg }

(* [b] is the first block with its name (later ones are duplicates). *)
let is_first by_name b = match Hashtbl.find_opt by_name b.bname with Some b' -> b' == b | None -> false

let has_errors ds = List.exists (fun d -> d.severity = Error) ds

(* Sort and check a hole map. *)
let sort_hmap binds = List.sort (fun (a, _) (b, _) -> compare a b) binds

let one_sync a = List.for_all (fun t -> List.length t.lbl.eta <= 1) a.trans

(* Hash tables keyed by states or transitions: the generic Hashtbl.hash
   looks at 10 meaningful values only, so composed (nested tuple) states
   that differ deep inside would all collide. *)
module Deep (T : sig type t end) = Hashtbl.Make (struct
  type t = T.t
  let equal = ( = )
  let hash x = Hashtbl.hash_param 1000 4000 x
end)
module StH = Deep (struct type t = state end)
module PairH = Deep (struct type t = state * state end)
module TrH = Deep (struct type t = trans end)
module SlH = Deep (struct type t = state * label end)

let deterministic a =
  let seen = SlH.create 64 in
  List.for_all
    (fun t ->
      match SlH.find_opt seen (t.src, t.lbl) with
      | Some d -> d = t.dst
      | None -> SlH.add seen (t.src, t.lbl) t.dst; true)
    a.trans

let summary a =
  let n = List.length in
  let props =
    (if a.holes = [] then [ "closed" ] else [])
    @ (if one_sync a then [ "1-synchronous" ] else [ "not 1-synchronous" ])
    @ if deterministic a then [ "deterministic" ] else [ "not deterministic" ]
  in
  Printf.sprintf "%s: %d state%s, %d transition%s, %d hole%s; %s" a.name (n a.states)
    (if n a.states = 1 then "" else "s")
    (n a.trans)
    (if n a.trans = 1 then "" else "s")
    (n a.holes)
    (if n a.holes = 1 then "" else "s")
    (String.concat ", " props)

(* Adds [x] to the ordered set ([list ref], [Hashtbl]). *)
let add_state (l, h) s =
  if not (Hashtbl.mem h s) then (
    Hashtbl.add h s ();
    l := s :: !l)

(* An explicit block: build the automaton and check it. *)
let explicit (b : block) (decls : decl list) : diag list * oa option =
  let ds = ref [] in
  let err pos fmt = Printf.ksprintf (fun m -> ds := error pos m :: !ds) fmt in
  let holes = ref [] in
  let states = (ref [], Hashtbl.create 16) in
  let init = ref None in
  let final = (ref [], Hashtbl.create 16) in
  let trans = ref [] in
  let seen_trans = Hashtbl.create 16 in
  List.iter
    (function
      | Holes hs ->
          List.iter
            (fun (j, jp) ->
              if List.mem j !holes then err jp "hole %s is declared twice" j
              else holes := !holes @ [ j ])
            hs
      | States ss -> List.iter (fun (s, _) -> add_state states s) ss
      | Initial (s, sp) -> (
          match !init with
          | Some _ -> err sp "%s has more than one initial state" b.bname
          | None ->
              init := Some s;
              add_state states s)
      | Final ss ->
          List.iter
            (fun (s, _) ->
              add_state states s;
              add_state final s)
            ss
      | Trans _ -> ())
    decls;
  (* Transitions last, so that holes may be declared after them. *)
  List.iter
    (function
      | Trans (src, _, dst, _, binds, alpha) ->
          let ok = ref true in
          List.iteri
            (fun i (j, jp, _) ->
              if List.exists (fun (j', _, _) -> j' = j) (List.filteri (fun i' _ -> i' < i) binds)
              then (
                ok := false;
                err jp "hole %s occurs twice in the hole map" j)
              else if not (List.mem j !holes) then (
                ok := false;
                if !holes = [] then
                  err jp "hole %s is not declared: %s has no holes (add `holes %s`)" j b.bname j
                else err jp "hole %s is not declared (holes of %s: %s)" j b.bname (String.concat ", " !holes)))
            binds;
          add_state states src;
          add_state states dst;
          if !ok then begin
            let eta = sort_hmap (List.map (fun (j, _, a) -> (j, a)) binds) in
            let t = { src; lbl = { eta; alpha }; dst } in
            if not (Hashtbl.mem seen_trans t) then (
              Hashtbl.add seen_trans t ();
              trans := t :: !trans)
          end
      | _ -> ())
    decls;
  let ds' = List.rev !ds in
  match !init with
  | None -> (ds' @ [ error b.bpos (Printf.sprintf "%s has no initial state (add `initial STATE`)" b.bname) ], None)
  | Some init ->
      let a =
        {
          name = b.bname;
          holes = !holes;
          states = List.rev !(fst states);
          init;
          final = List.rev !(fst final);
          trans = List.rev !trans;
        }
      in
      (ds', if has_errors ds' then None else Some a)

(* ---------------------------------------------------------- composition *)

(* [plug ~flat m s k] is M[S/k] (Definition 3, [plug] in OA.v), restricted
   to the states reachable from the initial state. With [flat], the states
   of [m] are tuples made by an earlier plug, and the state of [s] is
   appended to them: M[S1/j1][S2/j2] has states (m,s1,s2). *)
let plug ?(flat = false) (m : oa) (s : oa) (k : string) : oa =
  let pair sc sp = match (flat, sc) with true, T l -> T (l @ [ sp ]) | _ -> T [ sc; sp ] in
  (* the states of m and of s are numbered once; the product works on
     pairs of numbers, and builds each tuple state once *)
  let intern a =
    let ids = StH.create 64 and names = ref [] and n = ref 0 in
    let id st =
      match StH.find_opt ids st with
      | Some i -> i
      | None -> StH.add ids st !n; names := st :: !names; incr n; !n - 1
    in
    let out = Hashtbl.create 64 in
    List.iter (fun t -> let i = id t.src in Hashtbl.replace out i ((t.lbl, id t.dst) :: Option.value (Hashtbl.find_opt out i) ~default:[])) a.trans;
    let init = id a.init in
    let final = List.map id a.final in
    let names = Array.of_list (List.rev !names) in
    let out = Array.init (Array.length names) (fun i -> List.rev (Option.value (Hashtbl.find_opt out i) ~default:[])) in
    (init, final, names, out)
  in
  let m0, mfin, mname, mout = intern m and s0, sfin, sname, sout = intern s in
  let visited = Hashtbl.create 64 in
  let order = ref [] in
  let queue = Queue.create () in
  let visit x =
    match Hashtbl.find_opt visited x with
    | Some st -> st
    | None ->
        let st = pair mname.(fst x) sname.(snd x) in
        Hashtbl.add visited x st;
        order := (x, st) :: !order;
        Queue.add (x, st) queue;
        st
  in
  let trans = ref [] in
  ignore (visit (m0, s0));
  while not (Queue.is_empty queue) do
    let (i, j), src = Queue.pop queue in
    (* the same transition can come out twice: keep the first *)
    let seen = Hashtbl.create 8 in
    let add lbl x =
      if not (Hashtbl.mem seen (lbl, x)) then (
        Hashtbl.add seen (lbl, x) ();
        trans := { src; lbl; dst = visit x } :: !trans)
    in
    List.iter
      (fun ((lm : label), dm) ->
        match List.assoc_opt k lm.eta with
        | Some b ->
            List.iter
              (fun ((ls : label), ds) ->
                if ls.alpha = b then
                  add { eta = sort_hmap (List.remove_assoc k lm.eta @ ls.eta); alpha = lm.alpha } (dm, ds))
              sout.(j)
        | None -> add lm (dm, j))
      mout.(i)
  done;
  let states = List.rev !order in
  {
    name = m.name ^ "[" ^ s.name ^ "/" ^ k ^ "]";
    holes = List.filter (( <> ) k) m.holes @ s.holes;
    states = List.map snd states;
    init = pair m.init s.init;
    final = List.filter_map (fun ((i, j), st) -> if List.mem i mfin && List.mem j sfin then Some st else None) states;
    trans = List.rev !trans;
  }

(* Evaluates M[S1/j1, ..., Sn/jn] (fill in OA.v), checking the side
   conditions of Definition 3 for each plug. *)
let fill (lookup : string -> oa) (e : expr) : (oa, pos * string) result =
  let m0 = lookup (fst e.base) in
  let rec go m flat = function
    | [] -> Ok m
    | (sname, _, k, kp) :: rest ->
        let s = lookup sname in
        if not (List.mem k m.holes) then
          Error
            ( kp,
              if List.mem k m0.holes then Printf.sprintf "hole %s is filled twice" k
              else if m.holes = [] then Printf.sprintf "%s has no hole %s: it is closed" m0.name k
              else Printf.sprintf "%s has no hole %s (holes: %s)" m0.name k (String.concat ", " m.holes) )
        else
          match List.filter (fun j -> List.mem j m.holes) s.holes with
          | [] -> go (plug ~flat m s k) true rest
          | clash ->
              Error
                ( kp,
                  Printf.sprintf "cannot plug %s into %s: they share the hole%s %s (holes must be disjoint)"
                    s.name k
                    (if List.length clash > 1 then "s" else "")
                    (String.concat ", " clash) )
  in
  go m0 false e.fills

(* ----------------------------------------------------------------- file *)

let compare_diag a b = compare (a.pos.line, a.pos.col) (b.pos.line, b.pos.col)

let read (text : string) : file =
  let lines = String.split_on_char '\n' text in
  let ds = ref [] in
  let blocks = ref [] in
  (* the block being read: header, its lines, and the decls so far *)
  let cur = ref None in
  let close_block last =
    match !cur with
    | None -> ()
    | Some (name, pos, first, ex, decls) ->
        let body = match ex with Some e -> `Composite e | None -> `Explicit (List.rev decls) in
        blocks := { bname = name; bpos = pos; first; last; body } :: !blocks;
        cur := None
  in
  let last_nonblank = ref 0 in
  List.iteri
    (fun i s ->
      let n = i + 1 in
      match parse_line n s with
      | exception Syntax (pos, msg) -> ds := error pos msg :: !ds
      | Blank -> ()
      | Header (x, xp, e) ->
          close_block !last_nonblank;
          last_nonblank := n;
          cur := Some (x, xp, n, e, [])
      | Decl d -> (
          last_nonblank := n;
          match !cur with
          | None ->
              ds :=
                error { line = n; col = 1; stop = String.length s + 1 } "expected `oa NAME` before the first declaration"
                :: !ds
          | Some (_, _, _, Some _, _) ->
              ds :=
                error
                  { line = n; col = 1; stop = String.length s + 1 }
                  "a composition `oa NAME = ...` has no declarations; start a new automaton with `oa NAME`"
                :: !ds
          | Some (x, xp, first, None, decls) -> cur := Some (x, xp, first, None, d :: decls)))
    lines;
  close_block !last_nonblank;
  let blocks = List.rev !blocks in
  (* Names are unique. *)
  let by_name = Hashtbl.create 16 in
  List.iter
    (fun b ->
      if Hashtbl.mem by_name b.bname then
        ds := error b.bpos (Printf.sprintf "%s is defined twice" b.bname) :: !ds
      else Hashtbl.add by_name b.bname b)
    blocks;
  (* Build the explicit automata. *)
  let built : (string, oa option) Hashtbl.t = Hashtbl.create 16 in
  List.iter
    (fun b ->
      match b.body with
      | `Explicit decls when is_first by_name b ->
          let d, a = explicit b decls in
          ds := List.rev_append d !ds;
          Hashtbl.replace built b.bname a
      | _ -> ())
    blocks;
  (* Evaluate the compositions, in dependency order. *)
  let state : (string, [ `Busy | `Done ]) Hashtbl.t = Hashtbl.create 16 in
  let rec eval (b : block) : oa option =
    match b.body with
    | `Explicit _ -> Option.join (Hashtbl.find_opt built b.bname)
    | `Composite e -> (
        match Hashtbl.find_opt state b.bname with
        | Some `Done -> Option.join (Hashtbl.find_opt built b.bname)
        | Some `Busy -> None (* reported by the caller *)
        | None ->
            Hashtbl.replace state b.bname `Busy;
            let names = e.base :: List.map (fun (s, sp, _, _) -> (s, sp)) e.fills in
            let deps =
              List.map
                (fun (x, xp) ->
                  match Hashtbl.find_opt by_name x with
                  | None ->
                      ds := error xp (Printf.sprintf "no automaton is called %s" x) :: !ds;
                      None
                  | Some _ when Hashtbl.find_opt state x = Some `Busy ->
                      ds := error xp (Printf.sprintf "%s is defined in terms of itself" x) :: !ds;
                      None
                  | Some d -> eval d)
                names
            in
            let r =
              if List.mem None deps then None
              else
                let lookup x = Option.get (eval (Hashtbl.find by_name x)) in
                match fill lookup e with
                | Ok a -> Some { a with name = b.bname }
                | Error (pos, msg) ->
                    ds := error pos msg :: !ds;
                    None
            in
            Hashtbl.replace state b.bname `Done;
            Hashtbl.replace built b.bname r;
            r)
  in
  let automata =
    List.filter_map
      (fun b -> if is_first by_name b then Option.map (fun a -> (b, a)) (eval b) else None)
      blocks
  in
  (* Warnings and the summary of each automaton. *)
  List.iter
    (fun (b, a) ->
      if a.final = [] then
        ds :=
          {
            pos = b.bpos;
            severity = Warning;
            msg =
              (match b.body with
              | `Explicit _ -> Printf.sprintf "%s has no final state, so its language is empty (add `final STATE`)" a.name
              | `Composite _ -> Printf.sprintf "%s reaches no final state, so its language is empty" a.name);
          }
          :: !ds;
      ds := { pos = b.bpos; severity = Hint; msg = summary a } :: !ds)
    automata;
  { diags = List.stable_sort compare_diag (List.rev !ds); automata }

(* The first error, as "line N: message". *)
let first_error (f : file) =
  List.find_map
    (fun d -> if d.severity = Error then Some (Printf.sprintf "line %d: %s" d.pos.line d.msg) else None)
    f.diags
