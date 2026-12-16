(* JavaScript bindings: exports the global [oaLib] used by src/main.js.
   Each method takes a string and returns {ok, text, error}, except
   oaCheck, which returns an array of {line, col, endCol, severity, message}. *)

open Js_of_ocaml

let wrap f s =
  let ok, text, error =
    match f (Js.to_string s) with
    | r -> (true, r, "")
    | exception Failure m -> (false, "", m)
    | exception e -> (false, "", Printexc.to_string e)
  in
  object%js
    val ok = Js.bool ok
    val text = Js.string text
    val error = Js.string error
  end

let diagnostic (d : Oa_core.diagnostic) =
  object%js
    val line = d.line
    val col = d.col
    val endCol = d.end_col
    val severity = Js.string (match d.severity with `Error -> "error" | `Warning -> "warning" | `Hint -> "hint")
    val message = Js.string d.message
  end

let check s =
  match Oa_core.oa_check (Js.to_string s) with
  | ds -> Js.array (Array.of_list (List.map diagnostic ds))
  | exception _ -> Js.array [||]

let () =
  Js.export "oaLib"
    (object%js
       method erlToOa s = wrap Oa_core.erl_to_oa s
       method oaToDot s = wrap Oa_core.oa_to_dot s
       method oaCompose s = wrap Oa_core.oa_compose s
       method oaToCadp s = wrap Oa_core.oa_to_cadp s
       method oaCheck s = check s
    end)
