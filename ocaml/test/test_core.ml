(* Calls each operation once and checks the obvious. *)

let erl = "-module(hello).\n-export([main/0]).\nmain() -> self() ! hi.\n"

let check name cond = if not cond then (Printf.eprintf "FAIL: %s\n" name; exit 1)

let contains s sub =
  let n = String.length sub in
  let rec go i = i + n <= String.length s && (String.sub s i n = sub || go (i + 1)) in
  go 0

let fails f x = match f x with _ -> false | exception Failure _ -> true

let () =
  let oa = Oa_core.erl_to_oa erl in
  check "erl_to_oa names the module" (contains oa "hello");
  check "erl_to_oa rejects empty input" (fails Oa_core.erl_to_oa "  ");
  check "oa_to_dot gives a digraph" (contains (Oa_core.oa_to_dot oa) "digraph");
  check "oa_compose keeps the text" (contains (Oa_core.oa_compose oa) oa);
  check "oa_to_cadp gives a module" (contains (Oa_core.oa_to_cadp oa) "module");
  print_endline "ok"
