(* The four operations behind the buttons of the page and the steps of
   oatool. They are STUBS: replace the bodies with the real
   implementations. Every function takes and returns text; on an error it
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
     s0 -> s1 : start\n\
     s1 -> s0 : stop\n"
    name
    (List.length (non_empty_lines src))
    name

(* "OA → dot" button: OA text -> Graphviz dot. Stub: one node per non-comment line,
   chained in order. *)
let oa_to_dot (oa : string) : string =
  let ls = List.filter (fun l -> l.[0] <> '#') (non_empty_lines oa) in
  if ls = [] then fail "the OA text is empty";
  let b = Buffer.create 512 in
  let esc s =
    String.concat "\\\"" (String.split_on_char '"' s)
  in
  Buffer.add_string b "digraph oa {\n  rankdir=LR;\n  node [shape=box, fontname=\"Helvetica\"];\n";
  List.iteri (fun i l -> Printf.bprintf b "  n%d [label=\"%s\"];\n" i (esc l)) ls;
  List.iteri (fun i _ -> if i > 0 then Printf.bprintf b "  n%d -> n%d;\n" (i - 1) i) ls;
  Buffer.add_string b "}\n";
  Buffer.contents b

(* "Compose" button: OA text -> OA text. *)
let oa_compose (oa : string) : string =
  if String.trim oa = "" then fail "the OA text is empty";
  "# composed (stub)\n" ^ oa

(* "Export CADP" button: OA text -> CADP (LNT) text. *)
let oa_to_cadp (oa : string) : string =
  if String.trim oa = "" then fail "the OA text is empty";
  let body = String.concat "\n" (List.map (fun l -> "   -- " ^ l) (lines oa)) in
  Printf.sprintf
    "module OA is\n\n\
     -- CADP export (stub); original OA text:\n\
     %s\n\n\
     process MAIN [] is\n\
    \   null\n\
     end process\n\n\
     end module\n"
    body
