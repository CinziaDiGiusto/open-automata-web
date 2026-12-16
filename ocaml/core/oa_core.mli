(** Operations behind the buttons of the page and the steps of oatool.
    Each raises [Failure msg] on error. The OA text format is described in
    help/OA-format.md and implemented in {!Syntax}. *)

module Syntax = Oa_syntax

val erl_to_oa : string -> string
(** "Erlang → OA" button / [--translate]: Erlang source to OA text: one
    automaton per participant (spawned process, or exported function that
    sends or receives messages), one mailbox (size 1) per process, a
    forwarding coordinator, and their composition (help/Erlang-to-OA.md). *)

val oa_to_dot : string -> string
(** "OA → dot" button / [--dot]: OA text to Graphviz dot. Every automaton
    of the file is drawn, compositions included. *)

val oa_compose : string -> string
(** "Compose" button / [--compose]: replaces each composition
    [oa X = M[S/k, ...]] by the explicit automaton it denotes (reachable
    part). Text without compositions is returned unchanged. *)

val oa_to_cadp : string -> string
(** "Export CADP" button / [--cadp]: OA text to the CADP AUT format
    (https://cadp.inria.fr/man/aut.html). Exports the last composition
    [oa X = ...] of the file, or its only automaton. The initial state is 0;
    final states are dropped; a label is the emitted action, preceded by
    the hole map if holes remain ("{Q: recv} / pop"). *)

type severity = [ `Error | `Warning | `Hint ]

type diagnostic = { line : int; col : int; end_col : int; severity : severity; message : string }
(** Lines and columns count from 1; [end_col] is exclusive. *)

val oa_check : string -> diagnostic list
(** Diagnostics of OA text, for the editor: errors, warnings, and a
    one-line summary of each automaton (a hint on its name). Never fails. *)
