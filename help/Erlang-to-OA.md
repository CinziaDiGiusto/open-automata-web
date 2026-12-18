# From Erlang to open automata

**Erlang → OA** (`erl_to_oa`, `oatool INPUT.erl`) turns an Erlang module into open automata, written in the format of [OA-format.md](OA-format.md). It keeps only **communication**: who sends which message to whom, and who receives it. Data is abstracted away.

The translation reads any Erlang module; it is not limited to the constructs of [Erlang-fragment.md](Erlang-fragment.md). Constructs it does not need (maps, records, binaries, arithmetic, ...) are read and ignored.

## What is generated

```
participants      one closed OA per spawned process, and per exported function that sends or receives messages
mailboxes         one OA per participant: its buffer, of size 1, with the participant plugged into its hole
coordinator       one OA, with one hole per participant, that forwards the messages
composition       oa P_mb = buffer_P[P/P] for each participant P
                  oa system = coordinator[P_mb/P, ...]
```

The header comment lists the participants and the **network configuration**: who sends which messages to whom, one line per sender and receiver, for example `#   ping -> pong: finished, ping`. The network is static: every send has a destination the translation can compute (see Destinations).

**A process must not send messages to itself.** The translation builds the network first and stops with an error if a participant sends to itself, for example `self() ! m`:
`line 21: dummy sends msg to itself: programs where a process sends messages to itself are not supported`.

A message from P to Q travels like this, in **one** step of `system`:
P performs `Q!m`, its buffer forwards it as `P->Q:m`, the coordinator passes it on, and the buffer of Q stores it. Later, in another step, the buffer of Q delivers the message to Q (`dlv_Q_P_m`), and Q performs `P?m`.

Example, [examples/pingpong.erl](../examples/pingpong.erl): `ping` and `pong` are registered under their names and send to each other by name: `ping` sends `ping` three times, `pong` answers `pong`, and `ping` ends with `finished`.

```
oa ping                                   # participant
initial s0
final s1
s0 -> s1 : pong!finished
s0 -> s2 : pong!ping
s2 -> s0 : pong?pong

oa buffer_pong                            # mailbox of pong
holes pong
initial empty
final empty
empty -> (ping,ping) : ping->pong:ping                                  # store
(ping,ping) -> empty : {pong: ping?ping} / dlv_pong_ping_ping            # deliver
empty -> empty : {pong: ping!pong} / pong->ping:pong                     # forward
...

oa coordinator
holes pong, ping
initial c0
final c0
c0 -> c0 : {ping: ping->pong:ping, pong: ping->pong:ping} / ping->pong:ping
c0 -> c0 : {pong: dlv_pong_ping_ping} / dlv_pong_ping_ping
...

oa pong_mb = buffer_pong[pong/pong]
oa ping_mb = buffer_ping[ping/ping]
oa system = coordinator[pong_mb/pong, ping_mb/ping]
```

Press **Compose** to compute `system`, **OA → dot** to draw everything, **Export CADP** to get `system` as an `.aut` file.

### Participants

There are two kinds of participants:

- **Spawned processes.** A process created by `spawn` (also `spawn_link`, `spawn_monitor`, `spawn_opt`), with a fun (`spawn(fun () -> ... end)`, `spawn(fun f/0)`) or a function of the module (`spawn(?MODULE, f, [Args])`, with or without a node). There is **one participant per spawn site**: a spawn executed several times (in a loop, in a recursive function) gives one participant. If the arguments differ between executions, the ones that differ are unknown (and a send to such a pid is an error, see Destinations).
- **Exported functions that communicate.** Each exported function runs in a process of its own. If it sends or receives a message, it is a participant, and the processes it spawns can reach it through `self()`. An exported function that is also spawned somewhere is represented only by its spawned process.

An exported function that neither sends nor receives is not a participant: it is only executed to find the spawns, the registered names and the pids it passes. Messages sent to it are dropped, and the header comment lists them.

All participants run **from the start**: spawn is not an action.

Names: the function (`pong`, `main`), or for a spawned fun the variable that receives the pid (`Server = spawn(fun ...)` gives `server`), or else `p_LINE`. A suffix `_2`, `_3` makes them unique.

### Actions

| OA | Action | Meaning |
|---|---|---|
| participant P | `Q!m` | P sends m to Q |
| participant P | `S?m` | P receives m, sent by S |
| buffer of P | `{P: Q!m} / P->Q:m` | forwards an outgoing message (in every state) |
| buffer of P | `S->P:m` | stores an incoming message (only when empty) |
| buffer of P | `{P: S?m} / dlv_P_S_m` | delivers the stored message |
| coordinator | `{S: S->R:m, R: S->R:m} / S->R:m` | a message goes from the buffer of S to the buffer of R |
| coordinator | `{R: dlv_R_S_m} / dlv_R_S_m` | the buffer of R delivers a message |

**Buffers have size 1.** A sender waits while the receiver's buffer is full. The states of the buffer of P are `empty` and `(S,m)` (holding m from S); only `empty` is final.

### Messages

Data is ignored, so a message is reduced to its **tag**:

- an atom is its own tag: `stop` → `stop`;
- a tuple has the tag of its first atom: `{ping, self()}` → `ping`, `{self(), ping}` → `ping`;
- anything else is `msg`.

A receive pattern is read the same way: `{ping, From}` accepts the tag `ping`. A pattern with no atom (`X`, `_`, `{From, Msg}`) accepts **every** message. Guards are ignored.

### Destinations

The translation follows pids, not data:

- `self()`, the result of a spawn, the arguments of spawned functions and of local calls, funs and their captured variables;
- registered names: `register(a, Pid)` then `a ! m` or `whereis(a) ! m`;
- **pids passed in messages**: a message keeps its pids, atoms, tuples and lists (`{req, self()}`), and a receive pattern (`{req, From}`) gets them from the messages that can reach it;
- **pids kept in lists**: a list is known by what its elements can be (not by its length): `[P | Ps]` adds P, and `[H | T]`, `[A]`, `X <- L` give an element.

Pids in messages are found by repeating the analysis: each round records the messages sent to known destinations, and the next round's receives match their patterns against them, until nothing changes. When different messages give a pattern variable different pids, the receive is split by sender: in `{get, P} -> P ! Value`, the reply goes back to the client that asked, not to every client. When branches meet with different pids in a variable (an `if`, a `case`, a receive used afterwards), a send to it can go to any of them. Numbers, strings and lists are not processes: a send to them is dropped and listed (it would fail in Erlang).

Loops follow the values they carry: when a recursive call brings values its body has not seen (a list that grows, a pid that changes), or when its result grows, the body is analysed again with the values joined, until nothing changes. In [chorer/barber.erl](../examples/chorer/barber.erl), the shop keeps the waiting customers in a list it passes to itself, and its replies `finished` and `no_room` go to `customer` or `customer_2`.

**Dynamic networks are not supported.** A send whose destination cannot be computed is an error. Examples: a pid argument of an exported function (each exported function is analysed with unknown arguments), a pid argument that differs between the executions of a spawn, or a name that is never registered. To translate such a program, give the processes fixed names with `register`, or pass the pids as arguments, captured variables or in tuples. A message to an exported function that is not a participant is dropped and listed in the header comment.

### Control flow

- The clauses of a function, `case`, `if`, `receive`, `try ... catch` are choices: all branches are possible, since data is ignored.
- `receive ... after` can also take the `after` branch.
- Recursion gives loops. Tail recursion is exact; other recursion is over-approximated (a return may go to any caller of the same call).
- A list comprehension, and a fun passed to a function of another module (`lists:foreach(fun ..., L)`), may run any number of times.
- Calls to other modules have no effect, except `erlang:send/2`.

Each participant is then simplified: internal steps are removed, only reachable states are kept, and equivalent states are merged (strong bisimulation). A final state is a state where the process can terminate.

### Errors

- a syntax error: `line N: ...`;
- no `-export`, or an exported function that is not defined;
- no participant: no process is spawned and no exported function sends or receives a message;
- a send whose destination cannot be computed (`line N: P sends m to a process that cannot be determined (...): dynamic networks are not supported`);
- a process that sends a message to itself (`line N: P sends m to itself: ...`);
- more than 100 000 states while inlining calls.
