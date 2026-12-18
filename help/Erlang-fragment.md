# The Erlang fragment of the workbench

The left editor of the workbench takes an Erlang module. **Erlang → OA** (and `oatool`) translates it into open automata, written in the format of [OA-format.md](OA-format.md). Only the fragment of Erlang described here is translated. A program that uses anything else is rejected with an error message.

> The translation now implemented reads any Erlang module, not only this fragment, and keeps only communication: see [Erlang-to-OA.md](Erlang-to-OA.md). This page remains a reference for the constructs.

## Notation

`X` is a variable (`Pid`, `N`), `a` an atom, `E` an expression, `p` a pattern, `B` a body `E1, ..., En` (its value is the value of `En`), and `G` a guard. `[...]` in a syntax line means optional, and `...` means "more of the same".

A **pattern** `p` is built like an expression, from variables, `_`, atoms, numbers, strings, tuples and lists. Matching a pattern binds its unbound variables.

A **guard** `G` is a test: comparisons (`==`, `/=`, `<`, `>`, `=<`, `>=`, `=:=`, `=/=`), `and`, `or`, `not`, arithmetic, and the type tests `is_atom`, `is_integer`, `is_float`, `is_pid`, `is_tuple`, `is_list`. In `G1, G2` both must hold; in `G1; G2` one is enough.

## Summary

| Construct | Syntax | Example |
|---|---|---|
| [atom](#atom) | `a`, `'a'` | `ok`, `'Hello'` |
| [integer](#integer) | `i`, `$c` | `42`, `-3`, `$a` |
| [float](#float) | `d.d` | `3.14`, `1.0e3` |
| [boolean](#boolean) | `true`, `false` | `N > 0` |
| [tuple](#tuple) | `{E1, ..., En}` | `{req, self()}` |
| [list](#list) | `[E1, ..., En]`, `[E \| E]` | `[1, 2, 3]`, `[H \| T]` |
| [string](#string) | `"s"` | `"hello"` |
| [if](#if) | `if G -> B; ... end` | `if N > 0 -> pos; true -> neg end` |
| [case](#case) | `case E of p [when G] -> B; ... end` | `case X of ok -> 1; _ -> 0 end` |
| [receive](#receive) | `receive p [when G] -> B; ... end` | `receive {ping, P} -> P ! pong end` |
| [send](#send) | `E1 ! E2` | `Pid ! {self(), hello}` |
| [spawn](#spawn) | `spawn(fun () -> B end)`, `spawn(?MODULE, f, [E, ...])` | `spawn(?MODULE, loop, [0])` |
| [match](#match) | `p = E` | `{ok, V} = get()` |
| [function](#function) | `f(p, ...) [when G] -> B; ... .`, `f(E, ...)` | `fact(N) -> N * fact(N - 1).` |
| [register](#register) | `register(a, E)` | `register(server, Pid)` |
| [unregister](#unregister) | `unregister(a)` | `unregister(server)` |
| [rand:uniform](#randuniform) | `rand:uniform()`, `rand:uniform(E)` | `rand:uniform(2)` |
| [self](#self) | `self()` | `Me = self()` |
| [anonymous functions](#anonymous-functions) | `fun (p, ...) -> B end`, `F(E, ...)` | `F = fun (X) -> X + 1 end` |

## Data

### atom

```erlang
ok    'Hello world'    req
```

A constant that stands for itself. Atoms start with a lowercase letter, or are written between single quotes. They are used as message tags (`{req, X}`), results (`ok`), and registered names.

### integer

```erlang
42    -3    16#ff    $a
```

A whole number, of any size. `16#ff` is written in base 16, and `$a` is the character code of `a` (97). Operators: `+`, `-`, `*`, `div`, `rem`.

### float

```erlang
3.14    -0.5    1.0e3
```

A floating-point number. It needs digits on both sides of the dot. `/` always gives a float (`7 / 2` is `3.5`). Comparisons work across integers and floats: `1 == 1.0` is true, `1 =:= 1.0` is false.

### boolean

```erlang
true    false    N > 0    is_pid(P) andalso Done
```

There is no separate boolean type: booleans are the atoms `true` and `false`. Comparisons and type tests return them. `and`, `or`, `xor` and `not` combine them; `andalso` and `orelse` evaluate their right side only when needed.

### tuple

```erlang
{req, self(), 3}    {}
```

A fixed number of values grouped together. A tuple whose first element is an atom (a tag) is the usual shape of a message.

### list

```erlang
[1, 2, 3]    []    [H | T]    [0 | L]
```

A sequence of values of any length. `[H | T]` is the list with first element `H` followed by the list `T`; as a pattern, it splits a non-empty list into its head and tail. `L1 ++ L2` joins two lists.

### string

```erlang
"hello"    ""
```

A string is a list of character codes: `"hi"` is `[$h, $i]`, that is `[104, 105]`. All list operations and patterns apply to strings.

## Control

### if

```erlang
if
    N > 0 -> positive;
    N < 0 -> negative;
    true  -> zero
end
```

Evaluates the guards in order and runs the body of the first one that holds. If no guard holds, the process crashes, so the last guard is often `true`.

### case

```erlang
case Reply of
    {ok, V} when V > 0 -> V;
    {ok, _} -> 0;
    error -> -1
end
```

Evaluates `E`, then runs the body of the first clause whose pattern matches its value and whose guard holds. The variables of the pattern are bound in that body. If no clause matches, the process crashes.

### receive

```erlang
receive
    {ping, From} -> From ! pong;
    stop -> ok
end
```

Takes a message from the mailbox of the process. It looks at the messages in the order they arrived, and takes the first one that matches a clause; the other messages stay in the mailbox. If no message matches, the process waits until one arrives. The variables of the pattern are bound to parts of the message.

Not supported: the `after T -> B` timeout clause.

## Processes

### send

```erlang
Pid ! {self(), hello}
server ! stop
```

Sends the value of `E2` to the process `E1`, given by its pid or by a registered name. Sending never blocks: the message is added to the end of the receiver's mailbox. The value of the whole expression is the message.

### spawn

```erlang
Pid = spawn(fun () -> loop(0) end)
Pid = spawn(?MODULE, loop, [0])
```

Creates a new process that runs, in parallel with its creator, the function of arity 0 (first form) or the call `f(E, ...)` of the current module (second form). It returns the pid of the new process.

For the translation, the number of processes must be finite: `spawn` is not called inside a loop.

### register

```erlang
register(server, Pid)
```

Gives the name `a` to the process `E`. The name can then replace the pid as the destination of a send (`server ! req`). A process has at most one name, and a name belongs to at most one process at a time.

### unregister

```erlang
unregister(server)
```

Removes the name `a`. The process keeps running, but a send to the name `a` now crashes the sender (`badarg`), until the name is registered again.

### self

```erlang
Me = self()
Server ! {request, self()}
```

Returns the pid of the process that calls it. It is used to tell another process where to send its answer.

## Binding and functions

### match

```erlang
X = 3
{ok, V} = get_value()
[First | _] = List
```

Evaluates `E` and matches its value against the pattern `p`, binding the unbound variables of `p`. A variable is bound once: if `X` is already bound, `X = E` checks that `E` has the same value. If the match fails, the process crashes.

### function

```erlang
loop(0) -> done;
loop(N) when N > 0 ->
    self() ! N,
    loop(N - 1).
```

A function is a list of clauses with the same name and number of arguments, separated by `;` and ended by `.`. A call `f(E1, ..., En)` evaluates the arguments, then runs the first clause whose patterns match them and whose guard holds. Loops are written as recursion; a call in last position (tail call) does not grow the stack.

The program starts from `main/0`.

### rand:uniform

```erlang
X = rand:uniform()     % a float in [0.0, 1.0)
D = rand:uniform(6)    % an integer in 1..6
```

Returns a random number. For the translation the value is unknown, so a test on it (`if`, `case`, guard, match) can go either way: both branches become possible transitions of the automaton.

### anonymous functions

```erlang
Inc = fun (X) -> X + 1 end,
Y = Inc(41)

Sign = fun (N) when N >= 0 -> pos; (_) -> neg end
```

A function without a name, used as a value: it can be bound to a variable, passed as an argument, or given to `spawn`. It may have several clauses, like a named function, and it can use the variables bound where it is written. `F(E1, ..., En)` calls it.

## Not supported

- the `after` clause of `receive`;
- `try`, `catch`, `throw`;
- maps, records, binaries;
- list comprehensions;
- macros (`-define`) other than `?MODULE`;
- calls to other modules, except `rand:uniform`.

## Example

A module that uses these constructs (the translation to OA rejects it, since a process sends a message to itself):

```erlang
-module(hello).
-export([main/0, dummy/1]).

main() ->
    dummy(1),                 % function call
    dummy(2).

dummy(N) ->                   % function
    case N of                 % case
        1 ->                  % integer pattern
            M = 3 * N,        % match
            sendrecv(M),
            stop;             % atom
        _ ->
            G = 5 * N,
            sendrecv(G),
            dummy(N - 1)      % recursion
    end.

sendrecv(N) ->
    self() ! N,               % self, send
    receive                   % receive
        _ -> stop
    end.
```
