(** Operations behind the buttons of the page and the steps of oatool.
    Each raises [Failure msg] on error. *)

val erl_to_oa : string -> string
(** "Erlang → OA" button / [--translate]: Erlang source to OA text. *)

val oa_to_dot : string -> string
(** "OA → dot" button / [--dot]: OA text to Graphviz dot. *)

val oa_compose : string -> string
(** "Compose" button / [--compose]: OA text to OA text. *)

val oa_to_cadp : string -> string
(** "Export CADP" button / [--cadp]: OA text to CADP (LNT) text. *)
