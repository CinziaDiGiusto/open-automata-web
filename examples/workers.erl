%% A server and workers spawned in a loop. The workers learn the server's
%% pid from their argument; the server answers to a pid it receives, so
%% the destination of its reply is unknown to the translation.
-module(workers).
-export([main/0]).

main() ->
    Server = spawn(fun () -> server(0) end),
    start_workers(Server, 3).

start_workers(_Server, 0) ->
    ok;
start_workers(Server, N) ->
    spawn(?MODULE, worker, [Server]),
    start_workers(Server, N - 1).

worker(Server) ->
    Server ! {job, self()},
    receive
        {done, _Result} -> ok
    end.

server(Count) ->
    receive
        {job, From} ->
            From ! {done, Count * 2},
            server(Count + 1)
    end.
