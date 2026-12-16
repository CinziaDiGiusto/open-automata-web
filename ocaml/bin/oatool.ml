(* oatool: run the operations behind the page's buttons in batch mode.

   Pipeline:  INPUT --translate--> OA --compose x N--> OA
                 OA --> [--oa]   OA text
                 OA --> [--dot]  dot   [--render FMT: run Graphviz]
                 OA --> [--cadp] CADP (AUT)

   Usage: oatool [options] INPUT    (dune exec oatool -- --help) *)

type dest = Off | Default | File of string  (* Default: DIR/base.ext or stdout *)

let from = ref None
let compose = ref 0
let oa = ref Default
let dot = ref Off
let cadp = ref Off
let render = ref None
let outdir = ref None
let verbose = ref false
let input = ref None

let set_from = function
  | "erl" -> from := Some `Erl
  | "oa" -> from := Some `Oa
  | s -> raise (Arg.Bad (Printf.sprintf "--from: expected erl or oa, got %S" s))

let options =
  Arg.align
    [
      ("--from", Arg.String set_from, "erl|oa  kind of INPUT (default: from its extension)");
      ("--translate", Arg.Unit (fun () -> from := Some `Erl), " INPUT is Erlang: translate it to OA");
      ("--no-translate", Arg.Unit (fun () -> from := Some `Oa), " INPUT is already OA: skip the translation");
      ("--compose", Arg.Unit (fun () -> incr compose), " compose the OA; repeat to compose several times");
      ("--oa", Arg.String (fun f -> oa := File f), "FILE  write the OA text to FILE (on by default)");
      ("--no-oa", Arg.Unit (fun () -> oa := Off), " do not write the OA text");
      ("--dot", Arg.String (fun f -> dot := File f), "FILE  convert the OA to dot and write it to FILE");
      ( "--render",
        Arg.String (fun f -> render := Some f),
        "FMT  also run Graphviz `dot -TFMT` (svg, pdf, png...) on the dot file; implies --dot" );
      ("--cadp", Arg.String (fun f -> cadp := File f), "FILE  export the composed OA to CADP (AUT) and write it to FILE");
      ( "--all",
        Arg.Unit
          (fun () ->
            if !dot = Off then dot := Default;
            if !cadp = Off then cadp := Default;
            if !oa = Off then oa := Default),
        " write the OA, dot and CADP outputs" );
      ("-d", Arg.String (fun d -> outdir := Some d), "DIR  write outputs without a FILE as DIR/<input base>.{oa,dot,aut}");
      ("--outdir", Arg.String (fun d -> outdir := Some d), "DIR  same as -d");
      ("-v", Arg.Set verbose, " print each step on stderr");
    ]

let usage =
  "usage: oatool [options] INPUT\n\
   INPUT is an Erlang (.erl) or OA (.oa) file, or - for stdin (then give --from).\n\
   FILE may be - for stdout. Options:"

let log fmt = Printf.ksprintf (fun s -> if !verbose then prerr_endline ("oatool: " ^ s)) fmt

exception Step_error of string * string  (* step, message *)

let step name f x =
  log "%s" name;
  try f x with Failure m -> raise (Step_error (name, m))

let read_input = function
  | "-" -> In_channel.input_all stdin
  | f -> In_channel.with_open_bin f In_channel.input_all

let base_name input =
  if input = "-" then "stdin" else Filename.remove_extension (Filename.basename input)

let rec mkdir_p d =
  if d <> "" && d <> "." && d <> "/" && not (Sys.file_exists d) then (
    mkdir_p (Filename.dirname d);
    Sys.mkdir d 0o755)

(* Where an output goes: Some path, or None for stdout. *)
let resolve input ext = function
  | Off -> assert false
  | File "-" -> None
  | File f -> Some f
  | Default -> (
      match !outdir with
      | Some d -> Some (Filename.concat d (base_name input ^ ext))
      | None -> None)

let write what target text =
  match target with
  | None ->
      log "%s -> stdout" what;
      print_string text
  | Some f ->
      log "%s -> %s" what f;
      mkdir_p (Filename.dirname f);
      Out_channel.with_open_bin f (fun oc -> output_string oc text)

let run input =
  let kind =
    match !from with
    | Some k -> k
    | None -> (
        match Filename.extension input with
        | ".erl" -> `Erl
        | ".oa" -> `Oa
        | _ -> failwith "cannot tell whether INPUT is Erlang or OA; use --from erl or --from oa")
  in
  if !render <> None && !dot = Off then dot := Default;
  let src = read_input input in
  let oa_text = if kind = `Erl then step "Erlang -> OA" Oa_core.erl_to_oa src else src in
  let oa_text =
    let r = ref oa_text in
    for _ = 1 to !compose do
      r := step "compose" Oa_core.oa_compose !r
    done;
    !r
  in
  if !oa <> Off then write "OA" (resolve input ".oa" !oa) oa_text;
  if !dot <> Off then begin
    let target = resolve input ".dot" !dot in
    write "dot" target (step "OA -> dot" Oa_core.oa_to_dot oa_text);
    match (!render, target) with
    | None, _ -> ()
    | Some _, None -> failwith "--render needs the dot graph in a file: give --dot FILE or -d DIR"
    | Some fmt, Some f ->
        let out = Filename.remove_extension f ^ "." ^ fmt in
        let cmd = Printf.sprintf "dot -T%s %s -o %s" (Filename.quote fmt) (Filename.quote f) (Filename.quote out) in
        log "render: %s" cmd;
        if Sys.command cmd <> 0 then raise (Step_error ("render", "Graphviz `dot` failed (is it installed?)"))
  end;
  if !cadp <> Off then write "CADP" (resolve input ".aut" !cadp) (step "export CADP" Oa_core.oa_to_cadp oa_text)

let () =
  (try Arg.parse_argv Sys.argv options (fun f ->
       if !input <> None then raise (Arg.Bad "only one INPUT is allowed");
       input := Some f) usage
   with
   | Arg.Help m -> print_string m; exit 0
   | Arg.Bad m -> prerr_string m; exit 2);
  let input = match !input with Some i -> i | None -> prerr_string (Arg.usage_string options usage); exit 2 in
  try run input with
  | Step_error (s, m) -> Printf.eprintf "%s: %s: %s\n" input s m; exit 1
  | Failure m | Sys_error m -> Printf.eprintf "%s: %s\n" input m; exit 1
