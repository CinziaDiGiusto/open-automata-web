(** Operations behind the buttons of the page and the steps of oatool.
    Each raises [Failure msg] on error. *)

val erl_to_oa : string -> string
(** B1 / [--translate]: Erlang source to OA text. *)

val oa_to_dot : string -> string
(** B2 / [--dot]: OA text to Graphviz dot. *)

val oa_compose : string -> string
(** B3 / [--compose]: OA text to OA text. *)

val oa_to_cadp : string -> string
(** B4 / [--cadp]: OA text to CADP (LNT) text. *)
