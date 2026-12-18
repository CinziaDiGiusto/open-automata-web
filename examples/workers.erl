%% A server and workers spawned in a loop. The workers learn the server's
%% pid from their argument and send it a job; the server reports each job
%% to main, registered under its name, which waits for the three reports.
-module(workers).
-export([main/0]).

main() ->
    register(main, self()),
    Server = spawn(fun () -> server(0) end),
    start_workers(Server, 3),
    collect(3).

start_workers(_Server, 0) ->
    ok;
start_workers(Server, N) ->
    spawn(?MODULE, worker, [Server]),
    start_workers(Server, N - 1).

worker(Server) ->
    Server ! job.

server(Count) ->
    receive
        job ->
            main ! {done, Count * 2},
            server(Count + 1)
    end.

collect(0) ->
    ok;
collect(N) ->
    receive
        {done, _Result} -> collect(N - 1)
    end.
