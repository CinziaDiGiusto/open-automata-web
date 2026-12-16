(* A parser for Erlang modules, hand-written so that it compiles to wasm
   with no dependency. It keeps what the translation to open automata
   needs (control flow, calls, sends, receives, spawns, funs) and reduces
   the rest (maps, records, binaries, operators) to the list of its
   sub-expressions. Errors raise [Failure "line N: ..."]. *)

(* ------------------------------------------------------------------ AST *)

type expr = { d : desc; line : int; id : int (* unique per node *) }

and desc =
  | Var of string
  | Atom of string
  | Lit  (* number, character, string, binary, record field index *)
  | Tuple of expr list
  | List of expr list * expr option  (* [E1, ..., En | Tail] *)
  | Op of expr list  (* operators, maps, records: only the sub-expressions matter *)
  | Match of expr * expr  (* P = E *)
  | Send of expr * expr  (* E1 ! E2 *)
  | Call of expr * expr list  (* f(...), F(...), (fun ...)(...) *)
  | Remote of expr * expr * expr list  (* M:F(...) *)
  | Fun of string option * clause list  (* fun [Name](...) -> ... end *)
  | FunRef of expr option * expr * int  (* fun [M:]f/N *)
  | Block of expr list  (* begin ... end, maybe ... end *)
  | If of clause list
  | Case of expr * clause list
  | Receive of clause list * (expr * expr list) option  (* after T -> B *)
  | Try of expr list * clause list * clause list * expr list  (* body, of, catch, after *)
  | Comp of expr * qual list  (* list or binary comprehension *)
  | Catch of expr
  | Macro of string

and clause = { pats : expr list; guard : expr list list; body : expr list; cline : int }

and qual = Gen of expr * expr | Filter of expr

type fdef = { name : string; arity : int; clauses : clause list; fline : int }

type modul = { mname : string; exports : (string * int) list; funs : fdef list }

let fail line fmt = Printf.ksprintf (fun m -> failwith (Printf.sprintf "line %d: %s" line m)) fmt

(* ---------------------------------------------------------------- lexer *)

type tok =
  | VAR of string
  | ATOM of string
  | KW of string  (* reserved word *)
  | NUM of string
  | STR
  | CHAR
  | P of string  (* punctuation and operators *)
  | DOT  (* end of a form *)
  | EOF

let keywords =
  [ "after"; "and"; "andalso"; "band"; "begin"; "bnot"; "bor"; "bsl"; "bsr"; "bxor"; "case"; "catch"; "cond";
    "div"; "end"; "fun"; "if"; "let"; "not"; "of"; "or"; "orelse"; "receive"; "rem"; "try"; "when"; "xor";
    "maybe"; "else" ]

(* Longest first. *)
let puncts =
  [ "=:="; "=/="; "..."; "->"; "=>"; ":="; "::"; "||"; "<-"; "<="; "<<"; ">>"; ">="; "=<"; "=="; "/=";
    "++"; "--"; "?="; ".."; "+"; "-"; "*"; "/"; "!"; "?"; "#"; "("; ")"; "["; "]"; "{"; "}"; ","; ";"; ":";
    "="; "<"; ">"; "|"; "." ]

let is_digit c = c >= '0' && c <= '9'
let is_alnum c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || is_digit c || c = '_' || c = '@'

let tokenize (s : string) : (tok * int) array =
  let n = String.length s in
  let toks = ref [] in
  let line = ref 1 in
  let add t l = toks := (t, l) :: !toks in
  let i = ref 0 in
  (* skips an escape sequence starting after the backslash at !i *)
  let escape () =
    if !i >= n then fail !line "unfinished escape";
    let c = s.[!i] in
    incr i;
    match c with
    | '0' .. '7' ->
        let k = ref 1 in
        while !k < 3 && !i < n && s.[!i] >= '0' && s.[!i] <= '7' do incr i; incr k done
    | 'x' ->
        if !i < n && s.[!i] = '{' then (
          while !i < n && s.[!i] <> '}' do incr i done;
          incr i)
        else i := min n (!i + 2)
    | '^' -> incr i
    | '\n' -> incr line
    | _ -> ()
  in
  let quoted q =
    (* reads up to the closing quote q; returns the contents *)
    let start = !i in
    let l0 = !line in
    let b = Buffer.create 16 in
    while !i < n && s.[!i] <> q do
      (match s.[!i] with
      | '\\' ->
          let j = !i in
          incr i;
          escape ();
          Buffer.add_string b (String.sub s j (!i - j))
      | c ->
          if c = '\n' then incr line;
          Buffer.add_char b c;
          incr i)
    done;
    if !i >= n then fail l0 "unterminated %s" (if q = '"' then "string" else "quoted atom");
    incr i;
    ignore start;
    Buffer.contents b
  in
  while !i < n do
    let c = s.[!i] in
    let l = !line in
    if c = '\n' then (incr line; incr i)
    else if c = ' ' || c = '\t' || c = '\r' then incr i
    else if c = '%' then (while !i < n && s.[!i] <> '\n' do incr i done)
    else if c >= 'a' && c <= 'z' then (
      let j = ref !i in
      while !j < n && is_alnum s.[!j] do incr j done;
      let w = String.sub s !i (!j - !i) in
      i := !j;
      add (if List.mem w keywords then KW w else ATOM w) l)
    else if (c >= 'A' && c <= 'Z') || c = '_' then (
      let j = ref !i in
      while !j < n && is_alnum s.[!j] do incr j done;
      add (VAR (String.sub s !i (!j - !i))) l;
      i := !j)
    else if is_digit c then (
      let j = ref !i in
      let digits () = while !j < n && (is_alnum s.[!j]) do incr j done in
      while !j < n && (is_digit s.[!j] || s.[!j] = '_') do incr j done;
      if !j < n && s.[!j] = '#' then (incr j; digits ())
      else if !j + 1 < n && s.[!j] = '.' && is_digit s.[!j + 1] then (
        incr j;
        while !j < n && (is_digit s.[!j] || s.[!j] = '_') do incr j done;
        if !j < n && (s.[!j] = 'e' || s.[!j] = 'E') then (
          incr j;
          if !j < n && (s.[!j] = '+' || s.[!j] = '-') then incr j;
          while !j < n && is_digit s.[!j] do incr j done));
      add (NUM (String.sub s !i (!j - !i))) l;
      i := !j)
    else if c = '$' then (
      incr i;
      if !i >= n then fail l "unfinished character";
      if s.[!i] = '\\' then (incr i; escape ()) else (if s.[!i] = '\n' then incr line; incr i);
      add CHAR l)
    else if c = '"' then (
      incr i;
      ignore (quoted '"');
      add STR l)
    else if c = '\'' then (
      incr i;
      let a = quoted '\'' in
      add (ATOM a) l)
    else if c = '.' && (!i + 1 >= n || List.mem s.[!i + 1] [ ' '; '\t'; '\r'; '\n'; '%' ]) then (
      add DOT l;
      incr i)
    else
      match List.find_opt (fun p -> let k = String.length p in !i + k <= n && String.sub s !i k = p) puncts with
      | Some p ->
          add (P p) l;
          i := !i + String.length p
      | None -> fail l "unexpected character `%c`" c
  done;
  add EOF !line;
  Array.of_list (List.rev !toks)

(* --------------------------------------------------------------- parser *)

type st = { toks : (tok * int) array; mutable pos : int; mutable next_id : int; mutable modname : string }

let peek p = fst p.toks.(p.pos)
let peek2 p = if p.pos + 1 < Array.length p.toks then fst p.toks.(p.pos + 1) else EOF
let line p = snd p.toks.(p.pos)
let advance p = if p.pos < Array.length p.toks - 1 then p.pos <- p.pos + 1

let show = function
  | VAR v -> v
  | ATOM a -> a
  | KW k -> k
  | NUM x -> x
  | STR -> "a string"
  | CHAR -> "a character"
  | P x -> x
  | DOT -> "the final `.`"
  | EOF -> "the end of the file"

let err p what = fail (line p) "expected %s, found `%s`" what (show (peek p))
let expect p t what = if peek p = t then advance p else err p what
let accept p t = if peek p = t then (advance p; true) else false

let mk p line d =
  p.next_id <- p.next_id + 1;
  { d; line; id = p.next_id }

let sep_list p item sep =
  let rec go acc =
    let x = item p in
    if accept p sep then go (x :: acc) else List.rev (x :: acc)
  in
  go []

(* Expressions, by precedence (lowest first). *)
let rec expr p : expr =
  let l = line p in
  if accept p (KW "catch") then mk p l (Catch (expr p)) else expr100 p

and expr100 p =
  let l = line p in
  let e = expr150 p in
  match peek p with
  | P "=" -> advance p; mk p l (Match (e, expr100 p))
  | P "!" -> advance p; mk p l (Send (e, expr100 p))
  | P "?=" -> advance p; mk p l (Match (e, expr100 p))
  | _ -> e

and binary_right p next ops =
  let l = line p in
  let e = next p in
  match peek p with
  | (P o | KW o) when List.mem o ops ->
      advance p;
      mk p l (Op [ e; binary_right p next ops ])
  | _ -> e

and binary_left p next ops =
  let l = line p in
  let rec go e =
    match peek p with
    | (P o | KW o) when List.mem o ops ->
        advance p;
        go (mk p l (Op [ e; next p ]))
    | _ -> e
  in
  go (next p)

and expr150 p = binary_right p expr160 [ "orelse" ]
and expr160 p = binary_right p expr200 [ "andalso" ]

and expr200 p =
  let l = line p in
  let e = expr300 p in
  match peek p with
  | P ("==" | "/=" | "=<" | "<" | ">=" | ">" | "=:=" | "=/=") ->
      advance p;
      mk p l (Op [ e; expr300 p ])
  | _ -> e

and expr300 p = binary_right p expr400 [ "++"; "--" ]
and expr400 p = binary_left p expr500 [ "+"; "-"; "bor"; "bxor"; "bsl"; "bsr"; "or"; "xor" ]
and expr500 p = binary_left p expr600 [ "/"; "*"; "div"; "rem"; "band"; "and" ]

and expr600 p =
  let l = line p in
  match peek p with
  | P ("+" | "-") | KW ("bnot" | "not") ->
      advance p;
      mk p l (Op [ expr600 p ])
  | _ -> postfix p (primary p)

(* Calls, remote calls, record and map operations after a primary. *)
and postfix p e =
  let l = e.line in
  match peek p with
  | P "(" ->
      let args = args p in
      postfix p (mk p l (Call (e, args)))
  | P ":" ->
      advance p;
      let f = primary p in
      if peek p = P "(" then
        let args = args p in
        postfix p (mk p l (Remote (e, f, args)))
      else postfix p (mk p l (Op [ e; f ]))
  | P "#" -> (
      advance p;
      match peek p with
      | P "{" -> postfix p (mk p l (Op (e :: map_fields p)))
      | ATOM _ -> (
          advance p;
          match peek p with
          | P "." ->
              advance p;
              (match peek p with ATOM _ -> advance p | _ -> err p "a record field");
              postfix p (mk p l (Op [ e ]))
          | _ -> postfix p (mk p l (Op (e :: record_fields p))))
      | _ -> err p "a record name or `{` after `#`")
  | _ -> e

and args p =
  expect p (P "(") "`(`";
  if accept p (P ")") then []
  else
    let a = sep_list p expr (P ",") in
    expect p (P ")") "`,` or `)`";
    a

and map_fields p =
  expect p (P "{") "`{`";
  if accept p (P "}") then []
  else
    let fs =
      sep_list p
        (fun p ->
          let k = expr p in
          (match peek p with P ("=>" | ":=") -> advance p | _ -> err p "`=>` or `:=`");
          [ k; expr p ])
        (P ",")
    in
    expect p (P "}") "`,` or `}`";
    List.concat fs

and record_fields p =
  expect p (P "{") "`{`";
  if accept p (P "}") then []
  else
    let fs =
      sep_list p
        (fun p ->
          (match peek p with ATOM _ | VAR _ -> advance p | _ -> err p "a record field");
          expect p (P "=") "`=`";
          expr p)
        (P ",")
    in
    expect p (P "}") "`,` or `}`";
    fs

and primary p : expr =
  let l = line p in
  match peek p with
  | VAR v -> advance p; mk p l (Var v)
  | ATOM a -> advance p; mk p l (Atom a)
  | NUM _ | CHAR -> advance p; mk p l Lit
  | STR ->
      while peek p = STR do advance p done;
      mk p l Lit
  | P "(" ->
      advance p;
      let e = expr p in
      expect p (P ")") "`)`";
      e
  | P "{" ->
      advance p;
      if accept p (P "}") then mk p l (Tuple [])
      else
        let es = sep_list p expr (P ",") in
        expect p (P "}") "`,` or `}`";
        mk p l (Tuple es)
  | P "[" -> (
      advance p;
      if accept p (P "]") then mk p l (List ([], None))
      else
        let e = expr p in
        match peek p with
        | P "||" ->
            advance p;
            let qs = quals p in
            expect p (P "]") "`]`";
            mk p l (Comp (e, qs))
        | _ ->
            let rest = if accept p (P ",") then sep_list p expr (P ",") else [] in
            let tail = if accept p (P "|") then Some (expr p) else None in
            expect p (P "]") "`,`, `|` or `]`";
            mk p l (List (e :: rest, tail)))
  | P "<<" -> binary p
  | P "#" -> (
      advance p;
      match peek p with
      | P "{" -> mk p l (Op (map_fields p))
      | ATOM _ -> (
          advance p;
          match peek p with
          | P "." ->
              advance p;
              (match peek p with ATOM _ -> advance p | _ -> err p "a record field");
              mk p l Lit
          | _ -> mk p l (Op (record_fields p)))
      | _ -> err p "a record name or `{` after `#`")
  | P "?" -> (
      advance p;
      let name = match peek p with ATOM a | VAR a -> advance p; a | _ -> err p "a macro name" in
      match name with
      | "MODULE" -> mk p l (Atom p.modname)
      | "MODULE_STRING" | "FILE" | "LINE" | "FUNCTION_NAME" | "FUNCTION_ARITY" -> mk p l Lit
      | _ -> mk p l (Macro name))
  | KW "fun" -> fun_expr p
  | KW "begin" ->
      advance p;
      let b = body p in
      expect p (KW "end") "`end`";
      mk p l (Block b)
  | KW "maybe" ->
      advance p;
      let b = body p in
      let el = if accept p (KW "else") then clauses p ~guard_only:false else [] in
      expect p (KW "end") "`end`";
      if el = [] then mk p l (Block b) else mk p l (Try (b, [], el, []))
  | KW "if" ->
      advance p;
      let cs = sep_list p (fun p -> let g = guard p in expect p (P "->") "`->`"; { pats = []; guard = g; body = body p; cline = l }) (P ";") in
      expect p (KW "end") "`;` or `end`";
      mk p l (If cs)
  | KW "case" ->
      advance p;
      let e = expr p in
      expect p (KW "of") "`of`";
      let cs = clauses p ~guard_only:false in
      expect p (KW "end") "`;` or `end`";
      mk p l (Case (e, cs))
  | KW "receive" ->
      advance p;
      let cs = if peek p = KW "after" then [] else clauses p ~guard_only:false in
      let after =
        if accept p (KW "after") then (
          let t = expr p in
          expect p (P "->") "`->`";
          Some (t, body p))
        else None
      in
      expect p (KW "end") "`;`, `after` or `end`";
      mk p l (Receive (cs, after))
  | KW "try" ->
      advance p;
      let b = body p in
      let ofs = if accept p (KW "of") then clauses p ~guard_only:false else [] in
      let catches = if accept p (KW "catch") then clauses p ~guard_only:false else [] in
      let after = if accept p (KW "after") then body p else [] in
      expect p (KW "end") "`of`, `catch`, `after` or `end`";
      mk p l (Try (b, ofs, catches, after))
  | _ -> err p "an expression"

(* << ... >>: kept as a literal; its contents are skipped. *)
and binary p =
  let l = line p in
  advance p;
  let depth = ref 1 in
  while !depth > 0 do
    (match peek p with
    | P "<<" -> incr depth
    | P ">>" -> decr depth
    | EOF | DOT -> err p "`>>`"
    | _ -> ());
    advance p
  done;
  mk p l Lit

and quals p =
  sep_list p
    (fun p ->
      let e = expr p in
      match peek p with
      | P ("<-" | "<=") -> advance p; Gen (e, expr p)
      | _ -> Filter e)
    (P ",")

and fun_expr p =
  let l = line p in
  advance p;
  match (peek p, peek2 p) with
  | (ATOM _ | VAR _), P ":" ->
      let m = primary p in
      advance p;
      let f = primary p in
      expect p (P "/") "`/`";
      let n = match peek p with NUM x -> advance p; int_of_string_opt x | _ -> err p "an arity" in
      mk p l (FunRef (Some m, f, Option.value n ~default:0))
  | ATOM _, P "/" ->
      let f = primary p in
      advance p;
      let n = match peek p with NUM x -> advance p; int_of_string_opt x | _ -> err p "an arity" in
      mk p l (FunRef (None, f, Option.value n ~default:0))
  | VAR v, P "(" ->
      (* named fun: fun Name(...) -> ...; Name(...) -> ... end *)
      let cs =
        sep_list p
          (fun p ->
            (match peek p with VAR _ -> advance p | _ -> err p "the name of the fun");
            fun_clause p)
          (P ";")
      in
      expect p (KW "end") "`;` or `end`";
      mk p l (Fun (Some v, cs))
  | _ ->
      let cs = sep_list p fun_clause (P ";") in
      expect p (KW "end") "`;` or `end`";
      mk p l (Fun (None, cs))

and fun_clause p =
  let l = line p in
  let pats = args p in
  let g = if accept p (KW "when") then guard p else [] in
  expect p (P "->") "`->`";
  { pats; guard = g; body = body p; cline = l }

(* p [when G] -> B ; ... *)
and clauses p ~guard_only:_ =
  sep_list p
    (fun p ->
      let l = line p in
      let pat = expr p in
      let g = if accept p (KW "when") then guard p else [] in
      expect p (P "->") "`->`";
      { pats = [ pat ]; guard = g; body = body p; cline = l })
    (P ";")

(* G1, G2; G3: alternatives separated by ";" *)
and guard p =
  let conj p = sep_list p expr (P ",") in
  let rec go acc =
    let c = conj p in
    if accept p (P ";") then go (c :: acc) else List.rev (c :: acc)
  in
  go []

and body p = sep_list p expr (P ",")

(* ---------------------------------------------------------------- forms *)

let skip_form p =
  while peek p <> DOT && peek p <> EOF do advance p done;
  ignore (accept p DOT)

let parse (src : string) : modul =
  let p = { toks = tokenize src; pos = 0; next_id = 0; modname = "" } in
  let exports = ref [] in
  let funs : (string * int, fdef) Hashtbl.t = Hashtbl.create 16 in
  let order = ref [] in
  while peek p <> EOF do
    match peek p with
    | P "-" -> (
        advance p;
        match peek p with
        | ATOM "module" ->
            advance p;
            expect p (P "(") "`(`";
            (match peek p with ATOM m -> advance p; p.modname <- m | _ -> err p "a module name");
            expect p (P ")") "`)`";
            expect p DOT "`.`"
        | ATOM "export" ->
            advance p;
            expect p (P "(") "`(`";
            expect p (P "[") "`[`";
            if not (accept p (P "]")) then begin
              let fs =
                sep_list p
                  (fun p ->
                    let f = match peek p with ATOM f -> advance p; f | _ -> err p "a function name" in
                    expect p (P "/") "`/`";
                    let n = match peek p with NUM x -> advance p; int_of_string x | _ -> err p "an arity" in
                    (f, n))
                  (P ",")
              in
              expect p (P "]") "`,` or `]`";
              exports := !exports @ fs
            end;
            expect p (P ")") "`)`";
            expect p DOT "`.`"
        | _ -> skip_form p)
    | ATOM f ->
        let l = line p in
        let cs =
          sep_list p
            (fun p ->
              (match peek p with
              | ATOM g when g = f -> advance p
              | ATOM g -> fail (line p) "clause of %s/... found in the definition of %s" g f
              | _ -> err p "a function clause");
              fun_clause p)
            (P ";")
        in
        expect p DOT "`;` or `.` at the end of the function";
        let n = List.length (List.hd cs).pats in
        List.iter
          (fun c -> if List.length c.pats <> n then fail c.cline "the clauses of %s have different arities" f)
          cs;
        if Hashtbl.mem funs (f, n) then fail l "%s/%d is defined twice" f n;
        Hashtbl.add funs (f, n) { name = f; arity = n; clauses = cs; fline = l };
        order := (f, n) :: !order
    | DOT -> advance p
    | _ -> err p "a function definition or an attribute"
  done;
  { mname = p.modname; exports = !exports; funs = List.rev_map (Hashtbl.find funs) !order }
