(* The operations behind the buttons of the page and the steps of oatool.
   erl_to_oa is still a STUB; the OA format is in
   oa_syntax.ml (see help/OA-format.md). Every function takes and returns text; on an error it
   raises [Failure msg] (use [fail]). *)

let fail fmt = Printf.ksprintf failwith fmt

let lines s = String.split_on_char '\n' s

let non_empty_lines s =
  List.filter (fun l -> String.trim l <> "") (List.map String.trim (lines s))

(* Name given by "-module(NAME)." if present. *)
let erlang_module src =
  let prefix = "-module(" in
  let n = String.length prefix in
  List.find_map
    (fun l ->
      if String.length l > n && String.sub l 0 n = prefix then
        match String.index_opt l ')' with
        | Some j -> Some (String.trim (String.sub l n (j - n)))
        | None -> None
      else None)
    (non_empty_lines src)

(* "Erlang → OA" button: Erlang source -> OA text. *)
let erl_to_oa (src : string) : string =
  if String.trim src = "" then fail "the Erlang source is empty";
  let name = Option.value (erlang_module src) ~default:"anonymous" in
  Printf.sprintf
    "# OA generated from Erlang module %s (stub)\n\
     # source: %d lines\n\
     oa %s\n\
     initial s0\n\
     final s0\n\
     s0 -> s1 : start\n\
     s1 -> s0 : stop\n"
    name
    (List.length (non_empty_lines src))
    name

module Syntax = Oa_syntax

(* Reads OA text; fails with the first error. *)
let read_oa (oa : string) : Syntax.file =
  if String.trim oa = "" then fail "the OA text is empty";
  let f = Syntax.read oa in
  (match Syntax.first_error f with Some m -> failwith m | None -> ());
  f

let dot_string s =
  let b = Buffer.create (String.length s + 2) in
  Buffer.add_char b '"';
  String.iter (function '"' | '\\' as c -> Buffer.add_char b '\\'; Buffer.add_char b c | c -> Buffer.add_char b c) s;
  Buffer.add_char b '"';
  Buffer.contents b

(* "OA → dot" button: OA text -> Graphviz dot. Every automaton of the file,
   compositions included, is drawn; with several, each one is a cluster. *)
let oa_to_dot (oa : string) : string =
  let f = read_oa oa in
  if f.automata = [] then fail "the OA text defines no automaton (start with `oa NAME`)";
  let b = Buffer.create 1024 in
  Buffer.add_string b
    "digraph oa {\n\
    \  rankdir=LR;\n\
    \  fontname=\"Helvetica\";\n\
    \  node [shape=circle, fontname=\"Helvetica\"];\n\
    \  edge [fontname=\"Helvetica\", fontsize=11];\n";
  let single = List.length f.automata = 1 in
  (* Graphviz stacks clusters from the bottom: emit them in reverse so that
     the first automaton of the file is drawn on top. *)
  List.iter
    (fun (i, ((_ : Syntax.block), (a : Syntax.oa))) ->
      let ind = if single then "  " else "    " in
      if single then Printf.bprintf b "  label=%s;\n  labelloc=t;\n" (dot_string a.name)
      else Printf.bprintf b "  subgraph cluster_%d {\n    label=%s;\n" i (dot_string a.name);
      let id = Hashtbl.create 64 in
      List.iteri
        (fun n s ->
          let name = Printf.sprintf "n%d_%d" i n in
          Hashtbl.add id s name;
          let label = Syntax.string_of_state s in
          Printf.bprintf b "%s%s [label=%s%s%s];\n" ind name (dot_string label)
            (if String.length label > 4 then ", shape=ellipse" else "")
            (if List.mem s a.final then ", peripheries=2" else ""))
        a.states;
      Printf.bprintf b "%sinit%d [shape=point, width=0.08];\n%sinit%d -> %s;\n" ind i ind i (Hashtbl.find id a.init);
      List.iter
        (fun (t : Syntax.trans) ->
          Printf.bprintf b "%s%s -> %s [label=%s];\n" ind (Hashtbl.find id t.src) (Hashtbl.find id t.dst)
            (dot_string (Syntax.string_of_label ~sep:"\u{21A6}" ~slash:"/" t.lbl)))
        a.trans;
      if not single then Buffer.add_string b "  }\n")
    (List.rev (List.mapi (fun i x -> (i, x)) f.automata));
  Buffer.add_string b "}\n";
  Buffer.contents b

(* "Compose" button: OA text -> OA text. Each composition `oa X = M[S/k, ...]`
   is replaced by the automaton it denotes, written out explicitly, after a
   comment holding the original line. Text without compositions is returned
   unchanged. *)
let oa_compose (oa : string) : string =
  let f = read_oa oa in
  let lines = Array.of_list (String.split_on_char '\n' oa) in
  let replacement = Hashtbl.create 8 in
  List.iter
    (fun ((bl : Syntax.block), a) ->
      match bl.body with
      | `Composite _ ->
          Hashtbl.add replacement bl.first ("# " ^ String.trim lines.(bl.first - 1) ^ "\n" ^ Syntax.print a)
      | `Explicit _ -> ())
    f.automata;
  if Hashtbl.length replacement = 0 then oa
  else
    String.concat "\n"
      (Array.to_list
         (Array.mapi
            (fun i l ->
              match Hashtbl.find_opt replacement (i + 1) with
              | Some r -> String.sub r 0 (String.length r - 1) (* without the last newline *)
              | None -> l)
            lines))

type severity = [ `Error | `Warning | `Hint ]

type diagnostic = { line : int; col : int; end_col : int; severity : severity; message : string }

(* Squiggles of the OA editor: syntax and well-formedness errors, warnings,
   and a summary of each automaton (as a hint on its name). *)
let oa_check (oa : string) : diagnostic list =
  List.map
    (fun (d : Syntax.diag) ->
      {
        line = d.pos.line;
        col = d.pos.col;
        end_col = d.pos.stop;
        severity = (match d.severity with Error -> `Error | Warning -> `Warning | Hint -> `Hint);
        message = d.msg;
      })
    (Syntax.read oa).diags

(* The automaton that "Export CADP" writes: the last composition of the
   file, or the only automaton when there is no composition. *)
let exported (f : Syntax.file) : Syntax.oa =
  let composite ((b : Syntax.block), _) = match b.body with `Composite _ -> true | `Explicit _ -> false in
  match List.rev (List.filter composite f.automata) with
  | (_, a) :: _ -> a
  | [] -> (
      match f.automata with
      | [ (_, a) ] -> a
      | [] -> fail "the OA text defines no automaton (start with `oa NAME`)"
      | _ -> fail "several automata and no composition: add a composition `oa X = M[S/k, ...]` to say what to export")

(* A label of the AUT format: unquoted if it is [A-Za-z][A-Za-z0-9_]*,
   quoted otherwise. OA names never contain '"' nor non-ASCII characters. *)
let aut_label s =
  let plain =
    s <> ""
    && (match s.[0] with 'A' .. 'Z' | 'a' .. 'z' -> true | _ -> false)
    && String.for_all (function 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' -> true | _ -> false) s
  in
  if plain then s else "\"" ^ s ^ "\""

(* "Export CADP" button: OA text -> CADP AUT text (https://cadp.inria.fr/man/aut.html).
   The exported automaton is composed (Syntax.read does it); its initial state
   is 0, final states are dropped (AUT has none), and a label is the emitted
   action, preceded by the hole map when the automaton still has holes. *)
let oa_to_cadp (oa : string) : string =
  let a = exported (read_oa oa) in
  let states = a.init :: List.filter (fun s -> s <> a.init) a.states in
  let num = Hashtbl.create 64 in
  List.iteri (fun i s -> Hashtbl.replace num s i) states;
  let b = Buffer.create 1024 in
  Printf.bprintf b "des (0, %d, %d)\n" (List.length a.trans) (List.length states);
  List.iter
    (fun (t : Syntax.trans) ->
      Printf.bprintf b "(%d, %s, %d)\n" (Hashtbl.find num t.src)
        (aut_label (Syntax.string_of_label t.lbl))
        (Hashtbl.find num t.dst))
    a.trans;
  Buffer.contents b
