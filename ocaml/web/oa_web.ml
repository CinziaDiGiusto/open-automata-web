(* JavaScript bindings: exports the global [oaLib] used by src/main.js.
   Each method takes a string and returns {ok, text, error}. *)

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

let () =
  Js.export "oaLib"
    (object%js
       method erlToOa s = wrap Oa_core.erl_to_oa s
       method oaToDot s = wrap Oa_core.oa_to_dot s
       method oaCompose s = wrap Oa_core.oa_compose s
       method oaToCadp s = wrap Oa_core.oa_to_cadp s
    end)
